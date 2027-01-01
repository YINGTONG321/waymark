# Roadmap — Waymark & the Selfspace Suite

## Phase 1: Waymark v1 (Current Focus — No Paid Apple Dev Account Required)
- [x] Architecture, zero-knowledge E2EE spec & API contract
- [x] Self-hosted single-family Go + SQLite server (`waymarkd`) with Docker & Proxmox LXC deployment (`Server CI` green)
- [x] `SelfspaceCrypto` & `WaymarkCore` Swift packages
- [x] Native SwiftUI + Apple MapKit iOS app v0.1 MVP scaffold
- [x] Local Linux → iPhone build/deploy support via `xtool` (`Package.swift`, `xtool.yml`, `Info.plist`)
- [x] Manual-only GitHub Actions macOS `.ipa` workflow (`workflow_dispatch`, `macos-15-intel`)
- [ ] Real-device end-to-end testing against `waymarkd` on Proxmox (bootstrap → QR invite → Safe Zones → live SSE)
- [ ] Offline upload queue & background relaunch resilience (after reboot or memory termination)
- [ ] Real-device battery & geofence tuning (driving transitions, Safe Zone radius calibration)
- [ ] Optional 24h / 7d encrypted trip polyline rendering on MapKit when history retention is enabled
- [ ] UI polish (app icon, per-member `accentHex` pin colors, empty/permission states, printable Recovery Key sheet)

## Phase 2: Waymark v2 (With Paid Apple Developer Account)
- [ ] TestFlight beta for family & App Store release (AGPLv3 source + optional one-time paid convenience binary)
- [ ] Optional zero-knowledge APNs silent push relay for on-demand "Refresh Now" wake-ups while keeping background GPS at ~0%
- [ ] App Groups entitlement to share server/identity settings with future Selfspace apps
- [ ] Home Screen / Lock Screen WidgetKit widget showing family Safe Zone status

## Phase 3: Extracting the **Selfspace** Suite Monorepo
Once Waymark is battle-tested, extract `SelfspaceCrypto`, `SelfspaceNet`, and a shared `SelfspaceUI` design system into a unified `selfspace` monorepo powering additional focused, native iOS clients:
- **Selfspace Tunnel** (Tailscale / WireGuard VPN client using `NetworkExtension` so all other apps reach your homelab privately)
- **Selfspace Panel** (Proxmox / Homelab monitoring dashboard)
- **Selfspace Cam** (Frigate mobile client)
- **Selfspace Drive / Photos** (Nextcloud / self-hosted cloud & photo gallery clients)
- **Selfspace Chat** (Local LLM AI chat client)
- **Selfspace Vault** (Self-hosted password manager client)
