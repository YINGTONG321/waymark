# Waymark

> Part of the **Selfspace** open-source homelab iOS app suite.

**Waymark** is a self-hosted, ultra-low-battery, end-to-end encrypted family locator for iOS—built to replace bloated, subscription-walled trackers like Life360.

> **Status:** **v0.1 MVP scaffold** — `waymarkd` passes CI (`go vet`, `-race` tests, Docker build) and `WaymarkApp` compiles cleanly on Linux with `xtool`. Next up: real-device testing, offline queue, history trail UI, and visual polish for v1.0.

## Principles

- **KISS by design**: A clean native Apple MapKit view of your family, battery % / charging badges, and Safe Zones. No subscriptions, no paywalls, no ads, no bloat.
- **Battery-first**:
  - **Inside Safe Zones (Home, Work, etc.)**: Tracking is completely paused using Apple's hardware-accelerated `CLMonitor` geofences (~0% battery).
  - **Stationary / Walking outside Safe Zones**: Uses iOS Significant Location Changes + Visits.
  - **Driving**: Auto-detected by iOS's zero-power motion coprocessor (`CMMotionActivityManager`), temporarily stepping up to sparse road-accurate updates (~250–500m) with smooth map glide animation, then auto-pausing the moment you stop.
- **Zero-Knowledge End-to-End Encryption**: Coordinates, Safe Zones, battery state, and member names are encrypted on-device with `ChaCha20-Poly1305` before ever leaving your iPhone. The self-hosted server never sees your Family Key or plaintext locations.
- **Dead-simple Proxmox self-hosting**: Strictly single-family Go binary + embedded SQLite (WAL mode). No external Postgres/Redis containers. First boot prints a one-time bootstrap QR code in the logs to claim Family Leader, then permanently locks setup.

## Repository Structure

```text
waymark/
├── docs/                  # Architecture, E2EE protocol spec, and roadmap
├── server/                # Self-hosted Go + embedded SQLite server (waymarkd)
├── deploy/                # Docker Compose & Proxmox LXC install script
└── ios/
    ├── Packages/
    │   ├── SelfspaceCrypto/  # Reusable E2EE, Ed25519 auth & Recovery Key package
    │   └── WaymarkCore/      # Domain models, encrypted codecs, API client & QR URIs
    └── WaymarkApp/           # Native SwiftUI + MapKit iOS app (xtool + XcodeGen)
```

## Quick Start (Self-Hosted Server on Proxmox)

### Option A: Docker Compose

```bash
cd deploy
docker compose up -d
docker compose logs -f waymark
```

On first run, `waymarkd` prints a one-time **Bootstrap QR / Token**. Open the Waymark iOS app, tap **Set Up New Family**, scan the QR code, and save your printable **Recovery Key**.

### Option B: Proxmox LXC (Debian/Ubuntu)

See [deploy/proxmox/install-lxc.sh](deploy/proxmox/install-lxc.sh) for a lightweight systemd installation inside a minimal LXC container.

### Connectivity

Waymark is **server-agnostic HTTPS** and hardened for public exposure (Ed25519 signed requests, replay protection, strict rate limiting, zero-knowledge E2EE):
- **Cloudflare Tunnel / Tailscale Funnel**: Zero open router ports, zero battery overhead on family phones.
- **Reverse Proxy (Caddy / Traefik / Nginx)**: Point your custom domain to port `8080`.
- **Private Tailscale / WireGuard**: Works seamlessly over your tailnet URL as well.

## Building & Sideloading the iOS App (No Mac Required)

### Option A: Local Linux → iPhone via `xtool` (Recommended for Development)

Build, sign (even with a free Apple ID), and deploy directly to a USB-connected iPhone from Linux using [`xtool`](https://github.com/xtool-org/xtool) (no macOS required):

1. **Install prerequisites** (Arch / CachyOS example):
   ```bash
   sudo pacman -S usbmuxd libimobiledevice
   sudo systemctl enable --now usbmuxd
   yay -S swift-bin
   ```
   Download the `xtool` AppImage from the latest GitHub release and place it on your `PATH` (e.g. `~/.local/bin/xtool`).
2. **Download `Xcode.xip`** from https://developer.apple.com/download/all/?q=Xcode (requires free Apple ID browser login) and run one-time setup:
   ```bash
   xtool setup
   ```
3. **Enable Developer Mode** on your iPhone (`Settings → Privacy & Security → Developer Mode`), verify USB detection, and build/run Waymark:
   ```bash
   xtool devices
   cd ios/WaymarkApp
   xtool dev build   # compile only
   xtool dev run     # sign, install & launch on iPhone
   ```
   *(On first launch, trust your Apple ID in `Settings → General → VPN & Device Management`.)*

### Option B: GitHub Actions macOS `.ipa` Build (Manual / Final Builds)

`iOS Build (.ipa)` (`.github/workflows/ios-build.yml`) is manual-only (`workflow_dispatch`) so macOS runners don't slow down development PRs. Run it from the **Actions** tab whenever you want an unsigned `Waymark.ipa` artifact to sideload via **SideStore**, **AltStore**, or **Sideloadly**.

### Option C: Xcode on macOS

`ios/WaymarkApp/project.yml` is kept in sync for XcodeGen (`xcodegen generate`) if you want to build or archive from Xcode later.

## Documentation

- [Architecture, Cryptography & API Spec](docs/ARCHITECTURE.md)
- [Roadmap & Selfspace Suite Vision](docs/ROADMAP.md)

## License

Licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [LICENSE](LICENSE).
