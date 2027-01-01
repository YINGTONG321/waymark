import Foundation
import SelfspaceCrypto
import SwiftUI
import UIKit
import WaymarkCore

@MainActor
final class AppState: ObservableObject {
    @Published var isConfigured = false
    @Published var members: [DecryptedMember] = []
    @Published var sharedPlaces: [DecryptedSharedPlace] = []
    @Published var personalZones: [PersonalSafeZone] = []
    @Published var retention: RetentionPolicy = .off
    @Published var myRole: MemberRole = .member
    @Published var myMemberID: String = ""
    @Published var currentEpoch: Int = 1
    @Published var pendingRecoveryKeyToSave: String?
    @Published var errorMessage: String?

    let locationEngine = LocationEngine()

    private let keychain = KeychainStore()
    private var session: StoredSession?
    private var api: WaymarkAPIClient?
    private var identity: DeviceIdentity?
    private var familyKey: FamilyKey?
    private var sseTask: Task<Void, Never>?

    init() {
        personalZones = keychain.loadPersonalZones()
        sharedPlaces = keychain.loadCachedSharedPlaces()
        locationEngine.onLocationReady = { [weak self] payload in
            Task { @MainActor in
                await self?.uploadLocation(payload)
            }
        }
        restoreSession()
    }

    var allMonitoredZones: [MonitoredSafeZone] {
        SafeZoneRules.combinedZones(shared: sharedPlaces, personal: personalZones)
    }

    func restoreSession() {
        guard let stored = keychain.loadSession(),
              let url = URL(string: stored.serverURL),
              let id = try? DeviceIdentity(signingRaw: stored.ed25519PrivateKey, agreementRaw: stored.x25519PrivateKey),
              let fk = try? FamilyKey(rawData: stored.familyKey) else {
            isConfigured = false
            return
        }
        session = stored
        api = WaymarkAPIClient(baseURL: url)
        identity = id
        familyKey = fk
        myMemberID = stored.memberID
        myRole = stored.role
        currentEpoch = stored.epoch
        isConfigured = true

        locationEngine.start(zones: allMonitoredZones)
        Task {
            await syncFamilyState()
            startForegroundSSE()
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        guard isConfigured else { return }
        switch phase {
        case .active:
            locationEngine.publishStatusRefresh(force: true)
            Task { await syncFamilyState() }
            startForegroundSSE()
        case .background, .inactive:
            // Drop SSE immediately when backgrounded so network radio stays asleep.
            sseTask?.cancel()
            sseTask = nil
        @unknown default:
            break
        }
    }

    // MARK: - Onboarding

    func bootstrapAsLeader(bootstrapURI: String, displayName: String, accentHex: String = "#0A84FF") async throws {
        let invite = try QRCodeURI.parseBootstrap(bootstrapURI)
        let client = WaymarkAPIClient(baseURL: invite.serverURL)
        let newIdentity = DeviceIdentity()
        let newFamilyKey = FamilyKey()
        let recoveryKey = RecoveryKey()
        let profile = ProfilePayload(displayName: displayName, accentHex: accentHex)

        let res = try await client.bootstrap(
            token: invite.token,
            identity: newIdentity,
            recoveryKey: recoveryKey,
            familyKey: newFamilyKey,
            profile: profile
        )

        let stored = StoredSession(
            serverURL: invite.serverURL.absoluteString,
            memberID: res.memberId,
            role: res.role,
            epoch: res.epoch,
            displayName: displayName,
            accentHex: accentHex,
            ed25519PrivateKey: newIdentity.signingPrivateKey.rawRepresentation,
            x25519PrivateKey: newIdentity.agreementPrivateKey.rawRepresentation,
            familyKey: newFamilyKey.rawData
        )
        try keychain.saveSession(stored)
        pendingRecoveryKeyToSave = recoveryKey.formattedString
        restoreSession()
        locationEngine.requestPermissions()
    }

    func joinFamily(joinURI: String, displayName: String, accentHex: String = "#34C759") async throws {
        let invite = try QRCodeURI.parseJoin(joinURI)
        let client = WaymarkAPIClient(baseURL: invite.serverURL)
        let newIdentity = DeviceIdentity()
        let profile = ProfilePayload(displayName: displayName, accentHex: accentHex)

        let res = try await client.join(invite: invite, identity: newIdentity, profile: profile)

        let stored = StoredSession(
            serverURL: invite.serverURL.absoluteString,
            memberID: res.memberId,
            role: res.role,
            epoch: res.epoch,
            displayName: displayName,
            accentHex: accentHex,
            ed25519PrivateKey: newIdentity.signingPrivateKey.rawRepresentation,
            x25519PrivateKey: newIdentity.agreementPrivateKey.rawRepresentation,
            familyKey: invite.familyKey.rawData
        )
        try keychain.saveSession(stored)
        restoreSession()
        locationEngine.requestPermissions()
    }

    func recoverLeader(serverURLString: String, recoveryKeyString: String, displayName: String) async throws {
        let url = try QRCodeURI.validateServerURL(serverURLString)
        let recoveryKey = try RecoveryKey(formatted: recoveryKeyString)
        let client = WaymarkAPIClient(baseURL: url)
        let newIdentity = DeviceIdentity()

        let res = try await client.claimRecovery(recoveryKey: recoveryKey, newIdentity: newIdentity)
        let restoredKey = try recoveryKey.openFamilyKey(res.recoveryBlob, epoch: res.epoch)

        let stored = StoredSession(
            serverURL: url.absoluteString,
            memberID: res.memberId,
            role: res.role,
            epoch: res.epoch,
            displayName: displayName,
            accentHex: "#0A84FF",
            ed25519PrivateKey: newIdentity.signingPrivateKey.rawRepresentation,
            x25519PrivateKey: newIdentity.agreementPrivateKey.rawRepresentation,
            familyKey: restoredKey.rawData
        )
        try keychain.saveSession(stored)
        restoreSession()

        // Immediately rotate family key so the lost phone can no longer decrypt future pins.
        try? await rotateFamilyKey(removingMemberID: nil, recoveryKey: recoveryKey)
    }

    // MARK: - Sync & SSE

    func syncFamilyState() async {
        guard let api, let identity, var stored = session else { return }
        do {
            let state = try await api.fetchFamilyState(memberID: stored.memberID, identity: identity)

            // Unwrap rotated Family Key if epoch advanced.
            if let wrapped = state.wrappedKey, wrapped.epoch > stored.epoch {
                let newFK = try KeyWrapper.unwrap(
                    envelopeBase64URL: wrapped.blob,
                    recipientPrivateKey: identity.agreementPrivateKey,
                    recipientMemberID: stored.memberID,
                    epoch: wrapped.epoch
                )
                self.familyKey = newFK
                stored.familyKey = newFK.rawData
                stored.epoch = wrapped.epoch
                try? keychain.saveSession(stored)
                self.session = stored
                self.currentEpoch = wrapped.epoch
            }

            guard let fk = self.familyKey else { return }
            self.retention = state.retention
            self.currentEpoch = state.epoch

            var decodedMembers: [DecryptedMember] = []
            for m in state.members {
                if m.id == stored.memberID && m.role != stored.role {
                    stored.role = m.role
                    self.myRole = m.role
                    self.session = stored
                    try? keychain.saveSession(stored)
                }

                let profile = (try? PayloadCodec.decrypt(
                    ProfilePayload.self,
                    blob: m.profileBlob,
                    using: fk,
                    kind: .profile,
                    subjectID: m.ed25519Pub,
                    epoch: m.profileEpoch
                )) ?? ProfilePayload(displayName: "Family Member")

                var loc: LocationPayload?
                if let locBlob = m.locationBlob, let locEpoch = m.locationEpoch {
                    loc = try? PayloadCodec.decrypt(
                        LocationPayload.self,
                        blob: locBlob,
                        using: fk,
                        kind: .location,
                        subjectID: m.id,
                        epoch: locEpoch
                    )
                }

                let updatedAt = m.locationUpdatedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                decodedMembers.append(DecryptedMember(
                    id: m.id,
                    role: m.role,
                    ed25519Pub: m.ed25519Pub,
                    x25519Pub: m.x25519Pub,
                    profile: profile,
                    location: loc,
                    locationUpdatedAt: updatedAt
                ))
            }
            self.members = decodedMembers

            var decodedPlaces: [DecryptedSharedPlace] = []
            for p in state.sharedPlaces {
                if let payload = try? PayloadCodec.decrypt(
                    SharedPlacePayload.self,
                    blob: p.blob,
                    using: fk,
                    kind: .place,
                    subjectID: p.id,
                    epoch: p.keyEpoch
                ) {
                    decodedPlaces.append(DecryptedSharedPlace(
                        id: p.id,
                        payload: payload,
                        updatedAt: Date(timeIntervalSince1970: TimeInterval(p.updatedAt))
                    ))
                }
            }
            self.sharedPlaces = decodedPlaces
            keychain.saveCachedSharedPlaces(decodedPlaces)
            locationEngine.updateSafeZones(allMonitoredZones)
        } catch WaymarkAPIError.unauthorized {
            errorMessage = "This device was removed from the family or revoked."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startForegroundSSE() {
        sseTask?.cancel()
        guard let api, let identity, let stored = session else { return }
        sseTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    for try await _ in api.streamEvents(memberID: stored.memberID, identity: identity) {
                        await self?.syncFamilyState()
                    }
                } catch {
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    // MARK: - Uploads & Management

    func uploadLocation(_ payload: LocationPayload) async {
        guard let api, let identity, let fk = familyKey, let stored = session else { return }

        // Ask iOS for a short background execution window so geofence/visit uploads don't get suspended mid-flight.
        var bgTaskID: UIBackgroundTaskIdentifier = .invalid
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "WaymarkUploadLocation") {
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
                bgTaskID = .invalid
            }
        }
        defer {
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
                bgTaskID = .invalid
            }
        }

        do {
            let blob = try PayloadCodec.encrypt(
                payload,
                using: fk,
                kind: .location,
                subjectID: stored.memberID,
                epoch: currentEpoch
            )
            try await api.uploadLocation(blob: blob, keyEpoch: currentEpoch, memberID: stored.memberID, identity: identity)
        } catch WaymarkAPIError.staleKeyEpoch {
            await syncFamilyState()
        } catch {
            // Best-effort upload; next location trigger will retry.
        }
    }

    func createJoinQRString() async throws -> String {
        guard let api, let identity, let fk = familyKey, let stored = session else {
            throw WaymarkAPIError.unauthorized
        }
        let inv = try await api.createInvite(memberID: stored.memberID, identity: identity)
        let invite = FamilyJoinInvite(
            serverURL: api.baseURL,
            inviteToken: inv.token,
            familyKey: fk,
            epoch: inv.epoch,
            leaderEd25519Pub: identity.ed25519PublicKeyBase64URL
        )
        return QRCodeURI.buildJoinURI(invite)
    }

    func setRetention(_ policy: RetentionPolicy) async throws {
        guard let api, let identity, let stored = session else { return }
        try await api.updateRetention(policy, memberID: stored.memberID, identity: identity)
        self.retention = policy
    }

    func addSharedPlace(name: String, lat: Double, lon: Double, radius: Double, icon: String? = nil) async throws {
        guard let api, let identity, let fk = familyKey, let stored = session else { return }
        let placeID = UUID().uuidString.lowercased()
        let payload = SharedPlacePayload(name: name, lat: lat, lon: lon, radius: radius, icon: icon)
        let blob = try PayloadCodec.encrypt(payload, using: fk, kind: .place, subjectID: placeID, epoch: currentEpoch)
        try await api.upsertPlace(placeID: placeID, blob: blob, keyEpoch: currentEpoch, memberID: stored.memberID, identity: identity)
        await syncFamilyState()
    }

    func deleteSharedPlace(_ id: String) async throws {
        guard let api, let identity, let stored = session else { return }
        try await api.deletePlace(placeID: id, memberID: stored.memberID, identity: identity)
        await syncFamilyState()
    }

    func addPersonalSafeZone(name: String, lat: Double, lon: Double, radius: Double, icon: String? = nil) {
        guard personalZones.count < SafeZoneRules.maxPersonalZones else { return }
        personalZones.append(PersonalSafeZone(name: name, lat: lat, lon: lon, radius: radius, icon: icon))
        keychain.savePersonalZones(personalZones)
        locationEngine.updateSafeZones(allMonitoredZones)
    }

    func deletePersonalSafeZone(_ id: String) {
        personalZones.removeAll { $0.id == id }
        keychain.savePersonalZones(personalZones)
        locationEngine.updateSafeZones(allMonitoredZones)
    }

    func setMemberRole(memberID targetID: String, role: MemberRole) async throws {
        guard let api, let identity, let stored = session else { return }
        try await api.updateRole(targetID: targetID, role: role, memberID: stored.memberID, identity: identity)
        await syncFamilyState()
    }

    func rotateFamilyKey(removingMemberID: String?, recoveryKey: RecoveryKey? = nil) async throws {
        guard let api, let identity, var stored = session else { return }
        let newEpoch = currentEpoch + 1
        let newFK = FamilyKey()

        var wrapped: [String: String] = [:]
        for m in members where m.id != removingMemberID {
            wrapped[m.id] = try KeyWrapper.wrap(
                familyKey: newFK,
                recipientX25519PubBase64URL: m.x25519Pub,
                recipientMemberID: m.id,
                newEpoch: newEpoch
            )
        }

        var reencryptedPlaces: [String: String] = [:]
        for p in sharedPlaces {
            reencryptedPlaces[p.id] = try PayloadCodec.encrypt(
                p.payload,
                using: newFK,
                kind: .place,
                subjectID: p.id,
                epoch: newEpoch
            )
        }

        let newRecBlob = try recoveryKey?.sealFamilyKey(newFK, epoch: newEpoch)

        try await api.rotateKey(
            removeMemberID: removingMemberID,
            newEpoch: newEpoch,
            wrappedKeys: wrapped,
            recoveryBlob: newRecBlob,
            reencryptedPlaces: reencryptedPlaces,
            memberID: stored.memberID,
            identity: identity
        )

        self.familyKey = newFK
        self.currentEpoch = newEpoch
        stored.familyKey = newFK.rawData
        stored.epoch = newEpoch
        try keychain.saveSession(stored)
        self.session = stored
        await syncFamilyState()
    }

    func signOutLocally() {
        sseTask?.cancel()
        locationEngine.stop()
        keychain.clearSession()
        session = nil
        api = nil
        identity = nil
        familyKey = nil
        members = []
        sharedPlaces = []
        isConfigured = false
    }
}
