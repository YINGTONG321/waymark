package api

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/YINGTONG321/waymark/server/internal/config"
	"github.com/YINGTONG321/waymark/server/internal/crypto"
	"github.com/YINGTONG321/waymark/server/internal/sse"
	"github.com/YINGTONG321/waymark/server/internal/store"
)

type testIdentity struct {
	id         string
	edPub      ed25519.PublicKey
	edPriv     ed25519.PrivateKey
	edPubB64   string
	x25519B64  string
}

func newTestIdentity(t *testing.T) *testIdentity {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	xpub := make([]byte, 32)
	if _, err := rand.Read(xpub); err != nil {
		t.Fatal(err)
	}
	return &testIdentity{
		edPub:     pub,
		edPriv:    priv,
		edPubB64:  base64.RawURLEncoding.EncodeToString(pub),
		x25519B64: base64.RawURLEncoding.EncodeToString(xpub),
	}
}

func signedDo(t *testing.T, srv *httptest.Server, id *testIdentity, method, path string, body any) *http.Response {
	t.Helper()
	var raw []byte
	if body != nil {
		var err error
		raw, err = json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
	}
	req, err := http.NewRequest(method, srv.URL+path, bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	ts := strconv.FormatInt(time.Now().Unix(), 10)
	nonce, err := crypto.RandomHex(16)
	if err != nil {
		t.Fatal(err)
	}
	canonical := crypto.CanonicalRequestPayload(method, path, ts, nonce, raw)
	sig := ed25519.Sign(id.edPriv, canonical)

	if id.id != "" {
		req.Header.Set("X-Waymark-Member", id.id)
	}
	req.Header.Set("X-Waymark-Timestamp", ts)
	req.Header.Set("X-Waymark-Nonce", nonce)
	req.Header.Set("X-Waymark-Signature", base64.RawURLEncoding.EncodeToString(sig))

	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	return resp
}

func TestEndToEndFamilyLifecycle(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = st.Close() }()

	token, already, err := st.EnsureBootstrapToken(context.Background())
	if err != nil || already || token == "" {
		t.Fatalf("expected fresh bootstrap token, got already=%v err=%v", already, err)
	}

	cfg := config.Load()
	srv := httptest.NewServer(NewServer(cfg, st, sse.NewHub()))
	defer srv.Close()

	leader := newTestIdentity(t)
	recovery := newTestIdentity(t)
	member := newTestIdentity(t)

	// 1. Bootstrap fails with wrong token
	badPayload, _ := json.Marshal(map[string]any{
		"token":          "deadbeef",
		"ed25519Pub":     leader.edPubB64,
		"x25519Pub":      leader.x25519B64,
		"recoveryPubKey": recovery.edPubB64,
		"recoveryBlob":   "enc_rec_v1",
		"profileBlob":    "enc_leader_profile",
	})
	resp, err := http.Post(srv.URL+"/v1/bootstrap", "application/json", bytes.NewReader(badPayload))
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 for bad bootstrap token, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	// 2. Bootstrap succeeds with valid token
	goodPayload, _ := json.Marshal(map[string]any{
		"token":          token,
		"ed25519Pub":     leader.edPubB64,
		"x25519Pub":      leader.x25519B64,
		"recoveryPubKey": recovery.edPubB64,
		"recoveryBlob":   "enc_rec_v1",
		"profileBlob":    "enc_leader_profile",
	})
	resp, err = http.Post(srv.URL+"/v1/bootstrap", "application/json", bytes.NewReader(goodPayload))
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("expected 201 for bootstrap, got %d", resp.StatusCode)
	}
	var bootOut struct {
		MemberID string `json:"memberId"`
		Role     string `json:"role"`
		Epoch    int    `json:"epoch"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&bootOut); err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	leader.id = bootOut.MemberID

	// 3. Second bootstrap permanently locked (409)
	resp, err = http.Post(srv.URL+"/v1/bootstrap", "application/json", bytes.NewReader(goodPayload))
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusConflict {
		t.Fatalf("expected 409 on second bootstrap, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	// 4. Leader creates invite; member joins; reusing invite fails
	resp = signedDo(t, srv, leader, http.MethodPost, "/v1/invites", nil)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("expected 201 for invite, got %d", resp.StatusCode)
	}
	var inviteOut struct {
		Token string `json:"token"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&inviteOut)
	_ = resp.Body.Close()

	joinBody, _ := json.Marshal(map[string]any{
		"token":        inviteOut.Token,
		"ed25519Pub":   member.edPubB64,
		"x25519Pub":    member.x25519B64,
		"profileBlob":  "enc_member_profile",
		"profileEpoch": 1,
	})
	resp, err = http.Post(srv.URL+"/v1/join", "application/json", bytes.NewReader(joinBody))
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("expected 201 for join, got %d", resp.StatusCode)
	}
	var joinOut struct {
		MemberID string `json:"memberId"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&joinOut)
	_ = resp.Body.Close()
	member.id = joinOut.MemberID

	resp, _ = http.Post(srv.URL+"/v1/join", "application/json", bytes.NewReader(joinBody))
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 reusing single-use invite, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	// 5. Location upload with retention=off -> no history; enable 24h -> history recorded
	resp = signedDo(t, srv, member, http.MethodPut, "/v1/members/me/location", map[string]any{
		"blob":     "enc_loc_1",
		"keyEpoch": 1,
	})
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("expected 204 for location upload, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	resp = signedDo(t, srv, leader, http.MethodGet, "/v1/members/"+member.id+"/history", nil)
	var histOut struct {
		Points []store.HistoryPoint `json:"points"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&histOut)
	_ = resp.Body.Close()
	if len(histOut.Points) != 0 {
		t.Fatalf("expected 0 history points when retention=off, got %d", len(histOut.Points))
	}

	resp = signedDo(t, srv, leader, http.MethodPut, "/v1/family/config", map[string]string{"retention": "24h"})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 updating retention, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	resp = signedDo(t, srv, member, http.MethodPut, "/v1/members/me/location", map[string]any{
		"blob":     "enc_loc_2",
		"keyEpoch": 1,
	})
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("expected 204 for second location upload, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	resp = signedDo(t, srv, leader, http.MethodGet, "/v1/members/"+member.id+"/history", nil)
	_ = json.NewDecoder(resp.Body).Decode(&histOut)
	_ = resp.Body.Close()
	if len(histOut.Points) != 1 || histOut.Points[0].Blob != "enc_loc_2" {
		t.Fatalf("expected 1 history point enc_loc_2, got %+v", histOut.Points)
	}

	// 6. Member cannot create shared places (403); Leader can (204)
	resp = signedDo(t, srv, member, http.MethodPut, "/v1/places/home", map[string]any{
		"blob":     "enc_home",
		"keyEpoch": 1,
	})
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for member creating shared place, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	resp = signedDo(t, srv, leader, http.MethodPut, "/v1/places/home", map[string]any{
		"blob":     "enc_home",
		"keyEpoch": 1,
	})
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("expected 204 for leader creating shared place, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	// 7. Leader removes member & rotates key to epoch 2
	resp = signedDo(t, srv, leader, http.MethodPost, "/v1/family/rotate-key", map[string]any{
		"removeMemberId": member.id,
		"newEpoch":       2,
		"wrappedKeys": map[string]string{
			leader.id: "wrapped_fk_2_for_leader",
		},
		"recoveryBlob": "enc_rec_v2",
		"reencryptedPlaces": map[string]string{
			"home": "enc_home_v2",
		},
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for rotate-key, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	// Removed member immediately gets 401
	resp = signedDo(t, srv, member, http.MethodGet, "/v1/family/state", nil)
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 for removed member, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	// 8. Leader recovery replaces lost phone keys immediately
	newLeaderDevice := newTestIdentity(t)
	resp = signedDo(t, srv, recovery, http.MethodPost, "/v1/recovery/claim", map[string]any{
		"ed25519Pub":  newLeaderDevice.edPubB64,
		"x25519Pub":   newLeaderDevice.x25519B64,
		"profileBlob": "enc_leader_profile_new",
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for recovery claim, got %d", resp.StatusCode)
	}
	var recOut struct {
		MemberID     string `json:"memberId"`
		Epoch        int    `json:"epoch"`
		RecoveryBlob string `json:"recoveryBlob"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&recOut)
	_ = resp.Body.Close()
	if recOut.RecoveryBlob != "enc_rec_v2" || recOut.Epoch != 2 {
		t.Fatalf("unexpected recovery response: %+v", recOut)
	}
	newLeaderDevice.id = recOut.MemberID

	// Old leader phone is locked out; new leader phone works
	resp = signedDo(t, srv, leader, http.MethodGet, "/v1/family/state", nil)
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 for lost leader phone, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()

	resp = signedDo(t, srv, newLeaderDevice, http.MethodGet, "/v1/family/state", nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for recovered leader phone, got %d", resp.StatusCode)
	}
	_ = resp.Body.Close()
}
