# Roadmap — Waymark & the Selfspace Suite

## Phase 1: Waymark v1 (Current Focus — No Paid Apple Dev Account Required)
- [x] Architecture, zero-knowledge E2EE spec & API contract
- [x] Self-hosted single-family Go + SQLite server (`waymarkd`) with Docker & Proxmox LXC deployment
- [x] `SelfspaceCrypto` & `WaymarkCore` Swift packages
- [x] Native SwiftUI + Apple MapKit iOS app scaffold & GitHub Actions macOS `.ipa` build workflow
- [ ] Real-device battery & geofence tuning (driving transitions, Safe Zone radius calibration)
- [ ] Optional 24h / 7d encrypted trip polyline rendering on MapKit when history retention is enabled
- [ ] Polished onboarding & Recovery Key PDF/print sheet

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
