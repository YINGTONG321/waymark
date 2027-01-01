# Waymark Architecture, Cryptography & API Specification

**Version:** 1.0 (Draft)  
**Suite:** Selfspace  
**License:** AGPL-3.0

---

## 1. System Overview

Waymark is a strictly **single-family**, **zero-knowledge**, self-hosted location sharing system composed of:

1. **`waymarkd` (Server)**: A lightweight Go binary with embedded SQLite (WAL mode) that stores only opaque member IDs, public keys, rate-limit/auth metadata, and encrypted ciphertext blobs.
2. **`SelfspaceCrypto` (Swift Package)**: Pure-Swift cryptographic core (`CryptoKit`) providing `ChaCha20-Poly1305` AEAD, `Ed25519` request signing, `X25519` key wrapping, and human-readable Recovery Keys. Designed for extraction into the broader Selfspace suite.
3. **`WaymarkCore` (Swift Package)**: Encrypted payload schemas, QR URI codecs, HTTP/SSE API client, and Safe Zone logic.
4. **`WaymarkApp` (iOS App)**: Native SwiftUI + Apple MapKit app with hardware geofencing (`CLMonitor`), zero-power driving detection (`CMMotionActivityManager`), and Keychain-backed key storage.

```text
┌───────────────────────────┐            HTTPS (TLS)             ┌─────────────────────────────┐
│   Waymark iOS (Leader)    │ ──── Ed25519 Signed Requests ────▶ │   waymarkd (Go + SQLite)    │
│  • Keychain: Ed25519/X25519│ ◀──── Encrypted Blobs / SSE ───── │  • Strictly single-family   │
│  • Family Key (FK_e)      │                                    │  • Zero plaintext access    │
└─────────────┬─────────────┘                                    │  • Optional 24h/7d TTL      │
              │                                                  └──────────────▲──────────────┘
    Camera-to-Camera QR                                                         │
 (Server URL + 1-time Invite                                     HTTPS (TLS) + Ed25519 Auth
   Token + Family Key FK_e)                                                     │
              ▼                                                                 │
┌───────────────────────────┐                                                   │
│   Waymark iOS (Member)    │ ──────────────────────────────────────────────────┘
│  • Generates own keypair  │
│  • Encrypts pins with FK_e│
└───────────────────────────┘
```

---

## 2. Zero-Knowledge Security & Cryptography

### 2.1 Primitives
- **Symmetric AEAD:** `ChaCha20-Poly1305` (256-bit key, 96-bit random nonce, 128-bit Poly1305 tag). Wire format: `nonce (12B) || ciphertext || tag (16B)`.
- **Device Request Authentication:** `Ed25519` signatures. No long-lived plaintext bearer tokens cross the wire.
- **Key Wrapping (Key Rotation):** Ephemeral `X25519` ECDH + `HKDF-SHA256` (`salt = "waymark-keywrap-v1"`, `info = recipientMemberID || epoch`) + `ChaCha20-Poly1305`.
- **Recovery Key:** 256-bit random seed encoded as Crockford Base32 (`WMK-XXXX-XXXX-...`). Used to deterministically derive:
  - `RecoverySigningKey` (`Ed25519`, public key stored on server at bootstrap)
  - `RecoveryWrapKey` (`HKDF-SHA256`, encrypts the current Family Key into a zero-knowledge recovery vault blob on the server so a recovered Leader immediately regains decryption access without needing another device!)

### 2.2 Associated Data (AAD) Binding
Every AEAD ciphertext binds context in AAD so a compromised server cannot replay or swap ciphertexts across members, epochs, or data types:

```text
AAD = "waymark-v1|" + kind + "|" + subjectID + "|" + keyEpoch
```

Where `kind` is one of:
- `location` (`subjectID = memberID`)
- `profile` (`subjectID = ed25519Pub`)
- `place` (`subjectID = placeID`)
- `recovery` (`subjectID = "leader-recovery"`)

### 2.3 Device Request Authentication (Ed25519)
Every authenticated API request carries four headers:
- `X-Waymark-Member`: Member UUID
- `X-Waymark-Timestamp`: Unix timestamp in seconds (server enforces `|now - ts| <= 120s`)
- `X-Waymark-Nonce`: Random 16-byte hex string (server rejects duplicates within the 240s window)
- `X-Waymark-Signature`: Base64URL `Ed25519` signature over:

```text
METHOD + "\n" + REQUEST_URI + "\n" + TIMESTAMP + "\n" + NONCE + "\n" + LOWERCASE_HEX(SHA256(BODY))
```

### 2.4 Single-Family Bootstrap (Server -> Leader)
1. On first launch with an empty database, `waymarkd` generates a 32-byte random `bootstrap_token`, stores its SHA-256 hash in SQLite, and prints:
   - `waymark://bootstrap?url=<PUBLIC_URL>&token=<HEX>` (and an ASCII QR in terminal logs if `PUBLIC_URL` is configured).
2. The first user scans/enters the bootstrap QR in Waymark iOS.
3. The iOS app locally generates:
   - Device `Ed25519` + `X25519` keypairs (stored in Keychain)
   - Random 256-bit `FamilyKey` (`epoch = 1`)
   - Random 256-bit `RecoverySeed` (displayed once to the Leader to print/save)
   - Encrypted `recovery_blob` = `AEAD(RecoveryWrapKey, FamilyKey, AAD("recovery", "leader-recovery", 1))`
4. The iOS app calls `POST /v1/bootstrap` with the token, device public keys, `recovery_pub_key`, `recovery_blob`, and encrypted Leader profile.
5. `waymarkd` validates the token hash, creates the Leader record, deletes the bootstrap token, and **permanently locks** `/v1/bootstrap`.

### 2.5 QR Code Family Invite (Leader / Co-Leader -> Member)
1. Leader (or Co-Leader) taps **Invite Member**.
2. App calls `POST /v1/invites` (signed by Leader's `Ed25519` key). Server creates a single-use `invite_token` expiring in **10 minutes** (storing only its SHA-256 hash).
3. Leader's iPhone renders a QR code containing:
   ```text
   waymark://join?url=<URL>&invite=<TOKEN>&fk=<BASE64URL_FK>&epoch=<E>&leader=<BASE64URL_LEADER_ED25519_PUB>
   ```
   **Critical property:** `fk` passes strictly camera-to-camera; `waymarkd` never sees it.
4. New Member scans the QR, generates their own `Ed25519` + `X25519` keypairs, encrypts their profile with `fk`, and calls `POST /v1/join`.
5. `waymarkd` validates & immediately burns the invite token, stores the Member's public keys, and broadcasts a `member_joined` SSE event.

### 2.6 Member Removal & Automatic Key Rotation
When a Leader or Co-Leader removes a member `M`:
1. Their iPhone generates a fresh 256-bit `FK_{e+1}`.
2. For each remaining active member `R`, it wraps `FK_{e+1}` to `R.x25519_pub` using ephemeral `X25519` + `HKDF` + `ChaCha20-Poly1305`.
3. It also re-encrypts `recovery_blob` under the Leader's recovery wrap key (or skips if Co-Leader lacks recovery key; Leader refreshes on next sync) and re-encrypts shared family places under `FK_{e+1}`.
4. It sends an atomic `POST /v1/family/rotate-key` request.
5. Server revokes `M` immediately (rejecting all future requests from `M`), bumps `current_epoch = e + 1`, stores the wrapped envelopes for each remaining member, and notifies online clients via SSE.
6. Remaining members unwrap `FK_{e+1}` on next sync using their private `X25519` key. Removed member `M` can neither authenticate nor decrypt future updates.

### 2.7 Leader Recovery
If the Leader loses or wipes their iPhone:
1. On a new iPhone, tap **Recover Leader**, enter Server URL + printable **Recovery Key**.
2. App derives `RecoverySigningKey` + `RecoveryWrapKey`, generates new device `Ed25519`/`X25519` keys, and sends a `POST /v1/recovery/claim` signed by `RecoverySigningKey`.
3. Server verifies against `recovery_pub_key`, rotates the Leader's device keys (invalidating the lost phone immediately), and returns `recovery_blob` + current epoch.
4. New iPhone decrypts `FamilyKey` and immediately triggers a **Family Key Rotation** so the lost phone cannot decrypt future locations even if recovered by someone else.

---

## 3. Location Engine & Battery Optimization (iOS)

### 3.1 Three-Tier Power State Machine

| State | Trigger | iOS APIs Active | Estimated Drain |
| :--- | :--- | :--- | :--- |
| **`inSafeZone`** | `CLMonitor` enters a Shared Family Place or Personal Safe Zone | `CLMonitor` geofences only (all continuous/significant updates paused) | ~0% / day |
| **`passiveOutside`** | Exits all Safe Zones while stationary or walking | `startMonitoringSignificantLocationChanges()` + `startMonitoringVisits()` + `CLMonitor` | ~1–2% / day |
| **`drivingOutside`** | Outside Safe Zones AND `CMMotionActivityManager` detects `.automotive` | `kCLLocationAccuracyHundredMeters`, `distanceFilter = 250m`, `pausesLocationUpdatesAutomatically = true` | ~2–4% during commute, 0% when parked |

### 3.2 Safe Zones ("No-Track" Locations)
- **Two scopes**:
  - **Shared Family Places** (e.g., `Home`): Created/edited by Leader/Co-Leader, stored as E2EE blobs on the server so all family phones automatically register their geofences.
  - **Personal Safe Zones** (e.g., `Work`): Stored locally on the user's iPhone only. When entered, the phone sends a single encrypted pin using the zone's center coordinate and label (e.g., `"Work"`), then pauses tracking.
- **iOS 20-Region Limit**: Apple limits apps to 20 hardware-monitored geofences. Waymark caps Shared Places at 10 and Personal Safe Zones at 10 (total 20) and enforces a minimum radius of **150 meters** for reliable cell/Wi-Fi geofencing without GPS wakeups.

### 3.3 Encrypted Location Payload Schema (JSON inside AEAD)
```json
{
  "v": 1,
  "ts": 1767200000,
  "lat": 51.5074,
  "lon": -0.1278,
  "acc": 35.0,
  "spd": 13.4,
  "crs": 182.5,
  "mode": "driving",
  "safeZone": null,
  "bat": 0.82,
  "chg": true
}
```
When inside a Safe Zone:
```json
{
  "v": 1,
  "ts": 1767200500,
  "lat": 51.5100,
  "lon": -0.1300,
  "acc": 150.0,
  "spd": 0.0,
  "crs": -1.0,
  "mode": "paused",
  "safeZone": { "name": "Home", "radius": 150.0 },
  "bat": 0.81,
  "chg": true
}
```

---

## 4. HTTP & SSE API Summary

All JSON payloads are capped at **64 KB**. Per-IP token-bucket rate limiting applies to all endpoints, with stricter limits on unauthenticated endpoints (`/v1/bootstrap`, `/v1/join`, `/v1/recovery/claim`).

| Method & Path | Auth | Purpose |
| :--- | :--- | :--- |
| `GET /healthz` | None | Liveness probe (`{"status":"ok","bootstrapped":bool}`) |
| `POST /v1/bootstrap` | Bootstrap Token | Claim Family Leader once; permanently locks endpoint |
| `POST /v1/recovery/claim` | Recovery Ed25519 Sig | Replace lost Leader device keys & return `recovery_blob` |
| `POST /v1/invites` | Leader / Co-Leader | Create single-use 10-minute invite token |
| `POST /v1/join` | Invite Token | Register new member's public keys & encrypted profile |
| `GET /v1/family/state` | Any Member | Fetch config, all members + latest encrypted locations, encrypted shared places, and own pending key envelope |
| `PUT /v1/family/config` | Leader / Co-Leader | Update retention policy (`off`, `24h`, `7d`) |
| `PUT /v1/members/me/location` | Any Member | Overwrite current encrypted location (+ append to TTL history if enabled) |
| `GET /v1/members/{id}/history` | Any Member | Fetch encrypted history blobs for member within TTL window |
| `PUT /v1/members/me/profile` | Any Member | Update own encrypted profile blob (name / avatar color) |
| `PUT /v1/places/{id}` | Leader / Co-Leader | Create or update encrypted Shared Family Place |
| `DELETE /v1/places/{id}` | Leader / Co-Leader | Delete Shared Family Place |
| `PUT /v1/members/{id}/role` | Leader Only | Promote/demote Co-Leader (`co_leader` / `member`) |
| `POST /v1/family/rotate-key` | Leader / Co-Leader | Atomically remove optional member, bump epoch, store wrapped keys & re-encrypted places |
| `GET /v1/events` | Any Member | Server-Sent Events stream (`location_updated`, `state_changed`, `key_rotated`) |

---

## 5. Threat Model Summary

| Threat | Mitigation |
| :--- | :--- |
| **Compromised server / Proxmox backup leak** | Zero-knowledge E2EE: server holds only ciphertext; default retention is `off` (zero history). |
| **Compromised Cloudflare Tunnel / Reverse Proxy** | End-to-end encrypted payloads + Ed25519 signed requests; proxy only sees metadata & ciphertext. |
| **Replay / Request tampering** | Ed25519 signatures cover method, URI, body SHA-256, ±120s timestamp, and single-use nonce. |
| **Removed family member continues tracking** | Server revokes member immediately + Leader rotates Family Key (`FK_{e+1}`) wrapped only to remaining members. |
| **Public internet abuse / rogue family creation** | Strictly single-family; `/v1/bootstrap` locks permanently after first claim; invites are single-use with 10-min TTL. |
| **Lost Leader iPhone** | Recovery Key replaces Leader device keys on server and rotates `FK_{e+1}`, locking out the lost phone. |
