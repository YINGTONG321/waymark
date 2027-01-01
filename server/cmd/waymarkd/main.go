package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/YINGTONG321/waymark/server/internal/api"
	"github.com/YINGTONG321/waymark/server/internal/config"
	"github.com/YINGTONG321/waymark/server/internal/sse"
	"github.com/YINGTONG321/waymark/server/internal/store"
)

func main() {
	cfg := config.Load()

	st, err := store.Open(cfg.DBPath)
	if err != nil {
		log.Fatalf("waymarkd: failed to open store: %v", err)
	}
	defer func() { _ = st.Close() }()

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	token, alreadyBootstrapped, err := st.EnsureBootstrapToken(ctx)
	if err != nil {
		log.Fatalf("waymarkd: bootstrap check failed: %v", err)
	}

	if !alreadyBootstrapped {
		printBootstrapBanner(cfg.PublicURL, token)
	} else {
		log.Println("waymarkd: family already bootstrapped (setup locked)")
	}

	// Background TTL pruner for optional location history and expired invites.
	go func() {
		ticker := time.NewTicker(15 * time.Minute)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case now := <-ticker.C:
				if err := st.PruneExpired(ctx, now); err != nil {
					log.Printf("waymarkd: prune error: %v", err)
				}
			}
		}
	}()

	srv := &http.Server{
		Addr:              cfg.ListenAddr,
		Handler:           api.NewServer(cfg, st, sse.NewHub()),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
	}

	go func() {
		log.Printf("waymarkd: listening on %s (db=%s)", cfg.ListenAddr, cfg.DBPath)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("waymarkd: listen error: %v", err)
		}
	}()

	<-ctx.Done()
	log.Println("waymarkd: shutting down gracefully...")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutdownCtx)
}

func printBootstrapBanner(publicURL, token string) {
	displayURL := publicURL
	if displayURL == "" {
		displayURL = "https://YOUR-WAYMARK-HOST"
	}
	uri := fmt.Sprintf("waymark://bootstrap?url=%s&token=%s", url.QueryEscape(displayURL), token)
	fmt.Println("========================================================================")
	fmt.Println(" WAYMARK FIRST-TIME SETUP (ONE-TIME LEADER CLAIM)")
	fmt.Println("========================================================================")
	fmt.Printf(" Server URL : %s\n", displayURL)
	fmt.Printf(" Setup Token: %s\n", token)
	fmt.Printf(" Setup URI  : %s\n", uri)
	fmt.Println("------------------------------------------------------------------------")
	fmt.Println(" Open Waymark on the Family Leader's iPhone -> 'Set Up New Family'")
	fmt.Println(" and paste the Setup URI (or enter Server URL + Setup Token).")
	fmt.Println(" Once claimed, setup permanently locks itself.")
	fmt.Println("========================================================================")
}
