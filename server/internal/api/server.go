package api

import (
	"encoding/json"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/YINGTONG321/waymark/server/internal/config"
	"github.com/YINGTONG321/waymark/server/internal/crypto"
	"github.com/YINGTONG321/waymark/server/internal/sse"
	"github.com/YINGTONG321/waymark/server/internal/store"
)

type Server struct {
	cfg           config.Config
	store         *store.Store
	hub           *sse.Hub
	replay        *crypto.ReplayCache
	strictLimiter *rateLimiter
	memberLimiter *rateLimiter
	nowFn         func() time.Time
	mux           *http.ServeMux
}

func NewServer(cfg config.Config, st *store.Store, hub *sse.Hub) *Server {
	s := &Server{
		cfg:           cfg,
		store:         st,
		hub:           hub,
		replay:        crypto.NewReplayCache(),
		strictLimiter: newRateLimiter(10, time.Minute),  // 10 req/min for unauthenticated endpoints
		memberLimiter: newRateLimiter(120, time.Minute), // 120 req/min for authenticated members
		nowFn:         time.Now,
		mux:           http.NewServeMux(),
	}
	s.routes()
	return s
}

func (s *Server) routes() {
	s.mux.HandleFunc("GET /healthz", s.handleHealth)
	s.mux.HandleFunc("POST /v1/bootstrap", s.withRateLimit(s.strictLimiter, s.handleBootstrap))
	s.mux.HandleFunc("POST /v1/recovery/claim", s.withRateLimit(s.strictLimiter, s.handleRecoveryClaim))
	s.mux.HandleFunc("POST /v1/join", s.withRateLimit(s.strictLimiter, s.handleJoin))

	s.mux.HandleFunc("POST /v1/invites", s.withRateLimit(s.memberLimiter, s.handleCreateInvite))
	s.mux.HandleFunc("GET /v1/family/state", s.withRateLimit(s.memberLimiter, s.handleFamilyState))
	s.mux.HandleFunc("PUT /v1/family/config", s.withRateLimit(s.memberLimiter, s.handleUpdateConfig))
	s.mux.HandleFunc("PUT /v1/members/me/location", s.withRateLimit(s.memberLimiter, s.handleUpsertLocation))
	s.mux.HandleFunc("GET /v1/members/{id}/history", s.withRateLimit(s.memberLimiter, s.handleMemberHistory))
	s.mux.HandleFunc("PUT /v1/members/me/profile", s.withRateLimit(s.memberLimiter, s.handleUpdateProfile))
	s.mux.HandleFunc("PUT /v1/places/{id}", s.withRateLimit(s.memberLimiter, s.handleUpsertPlace))
	s.mux.HandleFunc("DELETE /v1/places/{id}", s.withRateLimit(s.memberLimiter, s.handleDeletePlace))
	s.mux.HandleFunc("PUT /v1/members/{id}/role", s.withRateLimit(s.memberLimiter, s.handleUpdateRole))
	s.mux.HandleFunc("POST /v1/family/rotate-key", s.withRateLimit(s.memberLimiter, s.handleRotateKey))
	s.mux.HandleFunc("GET /v1/events", s.withRateLimit(s.memberLimiter, s.handleEvents))
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("X-Frame-Options", "DENY")
	w.Header().Set("Cache-Control", "no-store")
	s.mux.ServeHTTP(w, r)
}

func (s *Server) clientIP(r *http.Request) string {
	if s.cfg.TrustProxy {
		if cf := strings.TrimSpace(r.Header.Get("CF-Connecting-IP")); cf != "" {
			return cf
		}
		if xff := strings.TrimSpace(r.Header.Get("X-Forwarded-For")); xff != "" {
			parts := strings.Split(xff, ",")
			return strings.TrimSpace(parts[0])
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func (s *Server) withRateLimit(lim *rateLimiter, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !lim.Allow(s.clientIP(r), s.nowFn()) {
			writeError(w, http.StatusTooManyRequests, "rate limit exceeded")
			return
		}
		next(w, r)
	}
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

type bucket struct {
	tokens float64
	last   time.Time
}

type rateLimiter struct {
	mu      sync.Mutex
	max     float64
	refill  float64 // tokens per second
	buckets map[string]*bucket
}

func newRateLimiter(maxPerWindow int, window time.Duration) *rateLimiter {
	return &rateLimiter{
		max:     float64(maxPerWindow),
		refill:  float64(maxPerWindow) / window.Seconds(),
		buckets: make(map[string]*bucket),
	}
}

func (rl *rateLimiter) Allow(key string, now time.Time) bool {
	rl.mu.Lock()
	defer rl.mu.Unlock()

	if len(rl.buckets) > 4096 {
		cutoff := now.Add(-10 * time.Minute)
		for k, b := range rl.buckets {
			if b.last.Before(cutoff) {
				delete(rl.buckets, k)
			}
		}
	}

	b, ok := rl.buckets[key]
	if !ok {
		rl.buckets[key] = &bucket{tokens: rl.max - 1, last: now}
		return true
	}

	elapsed := now.Sub(b.last).Seconds()
	if elapsed > 0 {
		b.tokens = min(rl.max, b.tokens+elapsed*rl.refill)
		b.last = now
	}
	if b.tokens < 1 {
		return false
	}
	b.tokens -= 1
	return true
}
