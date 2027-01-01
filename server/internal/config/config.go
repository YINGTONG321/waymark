package config

import (
	"os"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	ListenAddr   string
	DBPath       string
	PublicURL    string
	TrustProxy   bool
	InviteTTL    time.Duration
	MaxBodyBytes int64
}

func Load() Config {
	cfg := Config{
		ListenAddr:   envOr("WAYMARK_LISTEN", ":8080"),
		DBPath:       envOr("WAYMARK_DB_PATH", "./data/waymark.db"),
		PublicURL:    strings.TrimRight(os.Getenv("WAYMARK_PUBLIC_URL"), "/"),
		TrustProxy:   envBool("WAYMARK_TRUST_PROXY", false),
		InviteTTL:    10 * time.Minute,
		MaxBodyBytes: 64 * 1024, // 64 KB cap per request
	}

	if v := os.Getenv("WAYMARK_INVITE_TTL_SECONDS"); v != "" {
		if sec, err := strconv.Atoi(v); err == nil && sec >= 60 && sec <= 86400 {
			cfg.InviteTTL = time.Duration(sec) * time.Second
		}
	}

	return cfg
}

func envOr(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func envBool(key string, fallback bool) bool {
	v := strings.TrimSpace(strings.ToLower(os.Getenv(key)))
	if v == "" {
		return fallback
	}
	return v == "1" || v == "true" || v == "yes"
}
