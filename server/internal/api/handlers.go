package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/YINGTONG321/waymark/server/internal/crypto"
	"github.com/YINGTONG321/waymark/server/internal/sse"
	"github.com/YINGTONG321/waymark/server/internal/store"
)

func (s *Server) readBody(w http.ResponseWriter, r *http.Request) ([]byte, error) {
	r.Body = http.MaxBytesReader(w, r.Body, s.cfg.MaxBodyBytes)
	return io.ReadAll(r.Body)
}

func (s *Server) authenticateMember(w http.ResponseWriter, r *http.Request, body []byte) (store.Member, bool) {
	memberID := strings.TrimSpace(r.Header.Get("X-Waymark-Member"))
	tsHeader := strings.TrimSpace(r.Header.Get("X-Waymark-Timestamp"))
	nonceHeader := strings.TrimSpace(r.Header.Get("X-Waymark-Nonce"))
	sigHeader := strings.TrimSpace(r.Header.Get("X-Waymark-Signature"))

	if memberID == "" || tsHeader == "" || nonceHeader == "" || sigHeader == "" {
		writeError(w, http.StatusUnauthorized, "missing auth headers")
		return store.Member{}, false
	}

	member, err := s.store.GetActiveMember(r.Context(), memberID)
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unknown or revoked member")
		return store.Member{}, false
	}

	err = crypto.VerifySignedRequest(
		member.ID,
		member.Ed25519Pub,
		r.Method,
		r.URL.RequestURI(),
		tsHeader,
		nonceHeader,
		sigHeader,
		body,
		s.nowFn(),
		s.replay,
	)
	if err != nil {
		writeError(w, http.StatusUnauthorized, err.Error())
		return store.Member{}, false
	}

	return member, true
}

func isAdmin(role string) bool {
	return role == store.RoleLeader || role == store.RoleCoLeader
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	meta, err := s.store.GetMeta(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "database error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"status":       "ok",
		"bootstrapped": meta.Bootstrapped,
	})
}

type bootstrapRequest struct {
	Token          string `json:"token"`
	Ed25519Pub     string `json:"ed25519Pub"`
	X25519Pub      string `json:"x25519Pub"`
	RecoveryPubKey string `json:"recoveryPubKey"`
	RecoveryBlob   string `json:"recoveryBlob"`
	ProfileBlob    string `json:"profileBlob"`
}

func (s *Server) handleBootstrap(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	var req bootstrapRequest
	if err := json.Unmarshal(body, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json")
		return
	}

	if req.Token == "" || req.ProfileBlob == "" || req.RecoveryBlob == "" {
		writeError(w, http.StatusBadRequest, "missing required fields")
		return
	}
	if _, err := crypto.DecodeKey32(req.Ed25519Pub); err != nil {
		writeError(w, http.StatusBadRequest, "invalid ed25519Pub")
		return
	}
	if _, err := crypto.DecodeKey32(req.X25519Pub); err != nil {
		writeError(w, http.StatusBadRequest, "invalid x25519Pub")
		return
	}
	if _, err := crypto.DecodeKey32(req.RecoveryPubKey); err != nil {
		writeError(w, http.StatusBadRequest, "invalid recoveryPubKey")
		return
	}

	member, epoch, err := s.store.Bootstrap(
		r.Context(),
		req.Token,
		req.Ed25519Pub,
		req.X25519Pub,
		req.RecoveryPubKey,
		req.RecoveryBlob,
		req.ProfileBlob,
	)
	if err != nil {
		switch {
		case errors.Is(err, store.ErrAlreadyBootstrapped):
			writeError(w, http.StatusConflict, "server already bootstrapped")
		case errors.Is(err, store.ErrInvalidToken):
			writeError(w, http.StatusUnauthorized, "invalid bootstrap token")
		default:
			writeError(w, http.StatusInternalServerError, "bootstrap failed")
		}
		return
	}

	writeJSON(w, http.StatusCreated, map[string]any{
		"memberId": member.ID,
		"role":     member.Role,
		"epoch":    epoch,
	})
}

type recoveryClaimRequest struct {
	Ed25519Pub  string `json:"ed25519Pub"`
	X25519Pub   string `json:"x25519Pub"`
	ProfileBlob string `json:"profileBlob"`
}

func (s *Server) handleRecoveryClaim(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}

	meta, err := s.store.GetMeta(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "database error")
		return
	}
	if !meta.Bootstrapped || meta.RecoveryPubKey == "" {
		writeError(w, http.StatusConflict, "server not bootstrapped")
		return
	}

	tsHeader := strings.TrimSpace(r.Header.Get("X-Waymark-Timestamp"))
	nonceHeader := strings.TrimSpace(r.Header.Get("X-Waymark-Nonce"))
	sigHeader := strings.TrimSpace(r.Header.Get("X-Waymark-Signature"))
	if err := crypto.VerifySignedRequest(
		"recovery",
		meta.RecoveryPubKey,
		r.Method,
		r.URL.RequestURI(),
		tsHeader,
		nonceHeader,
		sigHeader,
		body,
		s.nowFn(),
		s.replay,
	); err != nil {
		writeError(w, http.StatusUnauthorized, err.Error())
		return
	}

	var req recoveryClaimRequest
	if err := json.Unmarshal(body, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json")
		return
	}
	if _, err := crypto.DecodeKey32(req.Ed25519Pub); err != nil {
		writeError(w, http.StatusBadRequest, "invalid ed25519Pub")
		return
	}
	if _, err := crypto.DecodeKey32(req.X25519Pub); err != nil {
		writeError(w, http.StatusBadRequest, "invalid x25519Pub")
		return
	}

	memberID, epoch, recBlob, err := s.store.ClaimRecovery(r.Context(), req.Ed25519Pub, req.X25519Pub, req.ProfileBlob)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "recovery failed")
		return
	}

	s.hub.Broadcast(sse.Event{Type: "state_changed", Epoch: epoch, ActorID: memberID})
	writeJSON(w, http.StatusOK, map[string]any{
		"memberId":     memberID,
		"role":         store.RoleLeader,
		"epoch":        epoch,
		"recoveryBlob": recBlob,
	})
}

func (s *Server) handleCreateInvite(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	member, ok := s.authenticateMember(w, r, body)
	if !ok {
		return
	}
	if !isAdmin(member.Role) {
		writeError(w, http.StatusForbidden, "only leader or co-leader can create invites")
		return
	}

	token, expiresAt, epoch, err := s.store.CreateInvite(r.Context(), member.ID, s.cfg.InviteTTL)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create invite")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"token":     token,
		"expiresAt": expiresAt,
		"epoch":     epoch,
	})
}

type joinRequest struct {
	Token        string `json:"token"`
	Ed25519Pub   string `json:"ed25519Pub"`
	X25519Pub    string `json:"x25519Pub"`
	ProfileBlob  string `json:"profileBlob"`
	ProfileEpoch int    `json:"profileEpoch"`
}

func (s *Server) handleJoin(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	var req joinRequest
	if err := json.Unmarshal(body, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json")
		return
	}
	if req.Token == "" || req.ProfileBlob == "" {
		writeError(w, http.StatusBadRequest, "missing required fields")
		return
	}
	if _, err := crypto.DecodeKey32(req.Ed25519Pub); err != nil {
		writeError(w, http.StatusBadRequest, "invalid ed25519Pub")
		return
	}
	if _, err := crypto.DecodeKey32(req.X25519Pub); err != nil {
		writeError(w, http.StatusBadRequest, "invalid x25519Pub")
		return
	}

	member, epoch, err := s.store.RedeemInviteAndJoin(
		r.Context(),
		req.Token,
		req.Ed25519Pub,
		req.X25519Pub,
		req.ProfileBlob,
		req.ProfileEpoch,
	)
	if err != nil {
		if errors.Is(err, store.ErrInvalidToken) {
			writeError(w, http.StatusUnauthorized, "invalid or expired invite")
			return
		}
		writeError(w, http.StatusInternalServerError, "join failed")
		return
	}

	s.hub.Broadcast(sse.Event{Type: "member_joined", Epoch: epoch, ActorID: member.ID})
	writeJSON(w, http.StatusCreated, map[string]any{
		"memberId": member.ID,
		"role":     member.Role,
		"epoch":    epoch,
	})
}

func (s *Server) handleFamilyState(w http.ResponseWriter, r *http.Request) {
	member, ok := s.authenticateMember(w, r, nil)
	if !ok {
		return
	}
	state, err := s.store.GetFamilyState(r.Context(), member.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load family state")
		return
	}
	writeJSON(w, http.StatusOK, state)
}

type configUpdateRequest struct {
	Retention string `json:"retention"`
}

func (s *Server) handleUpdateConfig(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	member, ok := s.authenticateMember(w, r, body)
	if !ok {
		return
	}
	if !isAdmin(member.Role) {
		writeError(w, http.StatusForbidden, "admin required")
		return
	}

	var req configUpdateRequest
	if err := json.Unmarshal(body, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json")
		return
	}
	if err := s.store.UpdateRetention(r.Context(), req.Retention); err != nil {
		if errors.Is(err, store.ErrBadInput) {
			writeError(w, http.StatusBadRequest, "retention must be off, 24h, or 7d")
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to update config")
		return
	}

	s.hub.Broadcast(sse.Event{Type: "state_changed", ActorID: member.ID})
	writeJSON(w, http.StatusOK, map[string]string{"retention": req.Retention})
}

type encryptedBlobRequest struct {
	Blob     string `json:"blob"`
	KeyEpoch int    `json:"keyEpoch"`
}

func (s *Server) handleUpsertLocation(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	member, ok := s.authenticateMember(w, r, body)
	if !ok {
		return
	}
	var req encryptedBlobRequest
	if err := json.Unmarshal(body, &req); err != nil || req.Blob == "" || req.KeyEpoch <= 0 {
		writeError(w, http.StatusBadRequest, "invalid location payload")
		return
	}

	if err := s.store.UpsertLocation(r.Context(), member.ID, req.Blob, req.KeyEpoch, s.nowFn()); err != nil {
		if errors.Is(err, store.ErrConflict) {
			writeError(w, http.StatusConflict, "stale key epoch; fetch family state to unwrap new key")
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to store location")
		return
	}

	s.hub.Broadcast(sse.Event{Type: "location_updated", Epoch: req.KeyEpoch, ActorID: member.ID})
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handleMemberHistory(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authenticateMember(w, r, nil); !ok {
		return
	}
	targetID := r.PathValue("id")
	if targetID == "" {
		writeError(w, http.StatusBadRequest, "missing member id")
		return
	}
	points, err := s.store.GetMemberHistory(r.Context(), targetID, s.nowFn())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to fetch history")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"points": points})
}

func (s *Server) handleUpdateProfile(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	member, ok := s.authenticateMember(w, r, body)
	if !ok {
		return
	}
	var req encryptedBlobRequest
	if err := json.Unmarshal(body, &req); err != nil || req.Blob == "" || req.KeyEpoch <= 0 {
		writeError(w, http.StatusBadRequest, "invalid profile payload")
		return
	}
	if err := s.store.UpdateProfile(r.Context(), member.ID, req.Blob, req.KeyEpoch); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update profile")
		return
	}
	s.hub.Broadcast(sse.Event{Type: "state_changed", Epoch: req.KeyEpoch, ActorID: member.ID})
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handleUpsertPlace(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	member, ok := s.authenticateMember(w, r, body)
	if !ok {
		return
	}
	if !isAdmin(member.Role) {
		writeError(w, http.StatusForbidden, "admin required")
		return
	}
	placeID := r.PathValue("id")
	var req encryptedBlobRequest
	if placeID == "" || json.Unmarshal(body, &req) != nil || req.Blob == "" || req.KeyEpoch <= 0 {
		writeError(w, http.StatusBadRequest, "invalid place payload")
		return
	}
	if err := s.store.UpsertPlace(r.Context(), placeID, req.Blob, req.KeyEpoch); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to save place")
		return
	}
	s.hub.Broadcast(sse.Event{Type: "state_changed", Epoch: req.KeyEpoch, ActorID: member.ID})
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handleDeletePlace(w http.ResponseWriter, r *http.Request) {
	member, ok := s.authenticateMember(w, r, nil)
	if !ok {
		return
	}
	if !isAdmin(member.Role) {
		writeError(w, http.StatusForbidden, "admin required")
		return
	}
	placeID := r.PathValue("id")
	if err := s.store.DeletePlace(r.Context(), placeID); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeError(w, http.StatusNotFound, "place not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to delete place")
		return
	}
	s.hub.Broadcast(sse.Event{Type: "state_changed", ActorID: member.ID})
	w.WriteHeader(http.StatusNoContent)
}

type roleUpdateRequest struct {
	Role string `json:"role"`
}

func (s *Server) handleUpdateRole(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	member, ok := s.authenticateMember(w, r, body)
	if !ok {
		return
	}
	if member.Role != store.RoleLeader {
		writeError(w, http.StatusForbidden, "only leader can change roles")
		return
	}
	targetID := r.PathValue("id")
	var req roleUpdateRequest
	if err := json.Unmarshal(body, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json")
		return
	}
	if err := s.store.UpdateMemberRole(r.Context(), targetID, req.Role); err != nil {
		switch {
		case errors.Is(err, store.ErrBadInput):
			writeError(w, http.StatusBadRequest, "role must be co_leader or member")
		case errors.Is(err, store.ErrNotFound):
			writeError(w, http.StatusNotFound, "member not found")
		default:
			writeError(w, http.StatusInternalServerError, "failed to update role")
		}
		return
	}
	s.hub.Broadcast(sse.Event{Type: "state_changed", ActorID: member.ID})
	w.WriteHeader(http.StatusNoContent)
}

type rotateKeyRequest struct {
	RemoveMemberID    string            `json:"removeMemberId"`
	NewEpoch          int               `json:"newEpoch"`
	WrappedKeys       map[string]string `json:"wrappedKeys"`
	RecoveryBlob      *string           `json:"recoveryBlob,omitempty"`
	ReencryptedPlaces map[string]string `json:"reencryptedPlaces,omitempty"`
}

func (s *Server) handleRotateKey(w http.ResponseWriter, r *http.Request) {
	body, err := s.readBody(w, r)
	if err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "body too large")
		return
	}
	member, ok := s.authenticateMember(w, r, body)
	if !ok {
		return
	}
	if !isAdmin(member.Role) {
		writeError(w, http.StatusForbidden, "admin required")
		return
	}
	var req rotateKeyRequest
	if err := json.Unmarshal(body, &req); err != nil || req.NewEpoch <= 1 {
		writeError(w, http.StatusBadRequest, "invalid rotate-key payload")
		return
	}

	err = s.store.RotateKey(
		r.Context(),
		member.Role,
		req.RemoveMemberID,
		req.NewEpoch,
		req.WrappedKeys,
		req.RecoveryBlob,
		req.ReencryptedPlaces,
	)
	if err != nil {
		switch {
		case errors.Is(err, store.ErrConflict):
			writeError(w, http.StatusConflict, "epoch mismatch")
		case errors.Is(err, store.ErrForbidden):
			writeError(w, http.StatusForbidden, "cannot remove member with equal or higher role")
		case errors.Is(err, store.ErrNotFound):
			writeError(w, http.StatusNotFound, "member not found")
		default:
			writeError(w, http.StatusInternalServerError, "key rotation failed")
		}
		return
	}

	s.hub.Broadcast(sse.Event{Type: "key_rotated", Epoch: req.NewEpoch, ActorID: member.ID})
	writeJSON(w, http.StatusOK, map[string]int{"epoch": req.NewEpoch})
}

func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authenticateMember(w, r, nil); !ok {
		return
	}

	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming unsupported")
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no") // Disable nginx/proxy buffering

	ch, unsubscribe := s.hub.Subscribe()
	defer unsubscribe()

	_, _ = fmt.Fprint(w, ": connected\n\n")
	flusher.Flush()

	heartbeat := time.NewTicker(25 * time.Second)
	defer heartbeat.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-heartbeat.C:
			_, _ = fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		case payload, open := <-ch:
			if !open {
				return
			}
			_, _ = fmt.Fprintf(w, "data: %s\n\n", payload)
			flusher.Flush()
		}
	}
}
