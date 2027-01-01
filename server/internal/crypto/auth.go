package crypto

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"strconv"
	"sync"
	"time"
)

const (
	MaxClockSkew = 120 * time.Second
	NonceWindow  = 2 * MaxClockSkew
)

var (
	ErrInvalidTimestamp = errors.New("timestamp out of acceptable window")
	ErrInvalidNonce     = errors.New("invalid or replayed nonce")
	ErrInvalidKey       = errors.New("invalid public key encoding")
	ErrInvalidSignature = errors.New("invalid request signature")
)

func SHA256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func ConstantTimeHexEqual(a, b string) bool {
	return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1
}

func RandomHex(nBytes int) (string, error) {
	buf := make([]byte, nBytes)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}

func NewUUID() (string, error) {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", err
	}
	b[6] = (b[6] & 0x0f) | 0x40 // version 4
	b[8] = (b[8] & 0x3f) | 0x80 // RFC 4122 variant
	return fmt.Sprintf("%08x-%04x-%04x-%04x-%012x",
		b[0:4], b[4:6], b[6:8], b[8:10], b[10:16]), nil
}

func DecodeKey32(b64 string) ([]byte, error) {
	raw, err := base64.RawURLEncoding.DecodeString(b64)
	if err != nil || len(raw) != 32 {
		return nil, ErrInvalidKey
	}
	return raw, nil
}

// ReplayCache prevents nonce replay within the allowed timestamp skew window.
type ReplayCache struct {
	mu      sync.Mutex
	entries map[string]time.Time
}

func NewReplayCache() *ReplayCache {
	return &ReplayCache{
		entries: make(map[string]time.Time),
	}
}

func (c *ReplayCache) CheckAndRecord(scope, nonce string, now time.Time) bool {
	c.mu.Lock()
	defer c.mu.Unlock()

	if len(c.entries) > 4096 {
		for k, exp := range c.entries {
			if now.After(exp) {
				delete(c.entries, k)
			}
		}
	}

	key := scope + ":" + nonce
	if exp, exists := c.entries[key]; exists && now.Before(exp) {
		return false
	}
	c.entries[key] = now.Add(NonceWindow)
	return true
}

func CanonicalRequestPayload(method, requestURI, tsHeader, nonceHeader string, body []byte) []byte {
	return []byte(method + "\n" + requestURI + "\n" + tsHeader + "\n" + nonceHeader + "\n" + SHA256Hex(body))
}

func VerifySignedRequest(
	scope string,
	pubKeyB64 string,
	method string,
	requestURI string,
	tsHeader string,
	nonceHeader string,
	sigB64 string,
	body []byte,
	now time.Time,
	replay *ReplayCache,
) error {
	tsSec, err := strconv.ParseInt(tsHeader, 10, 64)
	if err != nil {
		return ErrInvalidTimestamp
	}
	reqTime := time.Unix(tsSec, 0)
	diff := now.Sub(reqTime)
	if diff < -MaxClockSkew || diff > MaxClockSkew {
		return ErrInvalidTimestamp
	}

	if len(nonceHeader) < 16 || len(nonceHeader) > 128 {
		return ErrInvalidNonce
	}

	pubKey, err := DecodeKey32(pubKeyB64)
	if err != nil {
		return ErrInvalidKey
	}

	sig, err := base64.RawURLEncoding.DecodeString(sigB64)
	if err != nil || len(sig) != ed25519.SignatureSize {
		return ErrInvalidSignature
	}

	payload := CanonicalRequestPayload(method, requestURI, tsHeader, nonceHeader, body)
	if !ed25519.Verify(ed25519.PublicKey(pubKey), payload, sig) {
		return ErrInvalidSignature
	}

	// Only record the nonce after signature verification so unauthenticated callers cannot pollute the cache.
	if replay != nil && !replay.CheckAndRecord(scope, nonceHeader, now) {
		return ErrInvalidNonce
	}

	return nil
}
