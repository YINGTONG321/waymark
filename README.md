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

`waymarkd` is a single static Go binary backed by embedded SQLite (WAL mode). It requires no external Postgres or Redis containers and uses **<25 MB RAM** at runtime.

### Option A: Native Proxmox LXC (Recommended — Lightest)

1. **Create an unprivileged LXC in Proxmox:**
   - **Template:** Debian 12 (Bookworm) or Ubuntu 24.04
   - **Resources:** 1 vCPU, **512 MB RAM** *(needed briefly while Go compiles; runtime is <25 MB)*, 4 GB disk
   - **Network:** DHCP or static IP on your homelab VLAN/bridge

2. **Run the installer inside the LXC console** (replace `WAYMARK_PUBLIC_URL` with the HTTPS URL your family's iPhones will connect to):
   ```bash
   apt-get update && apt-get install -y curl
   WAYMARK_PUBLIC_URL="https://waymark.example.com" \
   WAYMARK_TRUST_PROXY="true" \
   bash -c "$(curl -fsSL https://raw.githubusercontent.com/YINGTONG321/waymark/main/deploy/proxmox/install-lxc.sh)"
   ```
   *(If deploying before `main` has the initial PR merged, clone the repo and run `deploy/proxmox/install-lxc.sh` locally.)*

   The script builds `/usr/local/bin/waymarkd`, creates a dedicated `waymark` system user, stores the SQLite database at `/var/lib/waymark/waymark.db`, and starts a hardened `systemd` unit (`waymarkd.service`) listening on port `8080`.

3. **Retrieve your one-time Setup URI / Token:**
   ```bash
   systemctl status waymarkd
   journalctl -u waymarkd -n 30 --no-pager
   ```
   Look for the `WAYMARK FIRST-TIME SETUP` banner containing `waymark://bootstrap?url=...&token=...`.

4. **Updating & Backups:**
   - **Update:** Re-run `/opt/waymark/deploy/proxmox/install-lxc.sh` with the same environment variables (pulls latest code, rebuilds, and restarts).
   - **Backups:** Standard Proxmox LXC snapshots / Proxmox Backup Server cover `/var/lib/waymark/waymark.db` automatically. Because all stored payloads are end-to-end encrypted, backups contain zero plaintext location data.

### Option B: Docker Compose (Proxmox VM or LXC with Nesting)

> If running Docker inside an unprivileged Proxmox LXC, enable **Nesting** first (`LXC → Options → Features → Nesting`).

1. **Clone the repository and configure your public URL:**
   ```bash
   git clone https://github.com/YINGTONG321/waymark.git
   cd waymark/deploy
   ```
   Edit [deploy/docker-compose.yml](deploy/docker-compose.yml) and set:
   - `WAYMARK_PUBLIC_URL`: your HTTPS URL (e.g. `https://waymark.example.com`)
   - `WAYMARK_TRUST_PROXY`: `"true"` if behind Cloudflare Tunnel / Caddy / Traefik / Nginx (so per-IP rate limiting reads real client IPs)

2. **Start the container and view the one-time Setup URI:**
   ```bash
   docker compose up -d
   docker compose logs -f waymark
   ```

### Exposing HTTPS to Family iPhones

Waymark iOS enforces **HTTPS** (plain HTTP is rejected except for `localhost`). Because all locations, Safe Zones, and names are end-to-end encrypted on-device and all API calls are Ed25519-signed with replay protection, any of these setups work safely:

- **Cloudflare Tunnel (zero open router ports):** Create a tunnel pointing `waymark.example.com` → `http://<LXC-IP>:8080` and keep `WAYMARK_TRUST_PROXY=true`.
- **Tailscale Funnel / Serve:**
  - Public HTTPS (no VPN needed on family phones): `tailscale funnel 8080`
  - Tailnet-only HTTPS (requires Tailscale on family phones): `tailscale serve 8080`
- **Reverse Proxy (Caddy / Traefik / Nginx Proxy Manager):**
  Example `Caddyfile`:
  ```caddyfile
  waymark.example.com {
      reverse_proxy <LXC-IP>:8080
  }
  ```
  *(Live foreground updates use Server-Sent Events on `/v1/events`; `waymarkd` sends `X-Accel-Buffering: no` automatically.)*

### Claiming Family Leader & Locking Setup

1. Verify the server is reachable over HTTPS:
   ```bash
   curl https://waymark.example.com/healthz
   # Expected: {"bootstrapped":false,"status":"ok"}
   ```
2. Open **Waymark** on the Family Leader's iPhone → **Set Up Server**, paste (or scan) the `waymark://bootstrap?...` URI from the server logs, and tap **Claim Family Leader**.
3. **Save your printable Recovery Key** (`WMK-XXXX-...`) somewhere safe—it is the only way to recover Leader access if you lose your iPhone.
4. Once claimed, `/v1/bootstrap` permanently locks itself (`/healthz` now reports `"bootstrapped":true`) so no one else can claim the server.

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
