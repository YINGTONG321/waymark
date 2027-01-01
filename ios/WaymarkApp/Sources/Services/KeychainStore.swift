import Foundation
import Security
import SelfspaceCrypto
import WaymarkCore

struct StoredSession: Codable {
    let serverURL: String
    let memberID: String
    var role: MemberRole
    var epoch: Int
    var displayName: String
    var accentHex: String
    let ed25519PrivateKey: Data
    let x25519PrivateKey: Data
    var familyKey: Data
}

/// Hardware-backed Keychain store for cryptographic keys and session metadata.
final class KeychainStore {
    private let service = "org.selfspace.waymark.keystore"
    private let sessionAccount = "session-v1"
    private let personalZonesKey = "waymark.personalSafeZones.v1"
    private let cachedSharedPlacesKey = "waymark.cachedSharedPlaces.v1"

    func loadSession() -> StoredSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: sessionAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(StoredSession.self, from: data)
    }

    func saveSession(_ session: StoredSession) throws {
        let data = try JSONEncoder().encode(session)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: sessionAccount,
        ]
        SecItemDelete(query as CFDictionary)

        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func clearSession() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: sessionAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    func loadPersonalZones() -> [PersonalSafeZone] {
        guard let data = UserDefaults.standard.data(forKey: personalZonesKey),
              let zones = try? JSONDecoder().decode([PersonalSafeZone].self, from: data) else {
            return []
        }
        return zones
    }

    func savePersonalZones(_ zones: [PersonalSafeZone]) {
        if let data = try? JSONEncoder().encode(zones) {
            UserDefaults.standard.set(data, forKey: personalZonesKey)
        }
    }

    func loadCachedSharedPlaces() -> [DecryptedSharedPlace] {
        guard let data = UserDefaults.standard.data(forKey: cachedSharedPlacesKey),
              let places = try? JSONDecoder().decode([CachedSharedPlace].self, from: data) else {
            return []
        }
        return places.map {
            DecryptedSharedPlace(id: $0.id, payload: $0.payload, updatedAt: Date(timeIntervalSince1970: $0.updatedAt))
        }
    }

    func saveCachedSharedPlaces(_ places: [DecryptedSharedPlace]) {
        let cached = places.map {
            CachedSharedPlace(id: $0.id, payload: $0.payload, updatedAt: $0.updatedAt.timeIntervalSince1970)
        }
        if let data = try? JSONEncoder().encode(cached) {
            UserDefaults.standard.set(data, forKey: cachedSharedPlacesKey)
        }
    }
}

private struct CachedSharedPlace: Codable {
    let id: String
    let payload: SharedPlacePayload
    let updatedAt: TimeInterval
}
