import Foundation
import SelfspaceCrypto

public enum MemberRole: String, Codable, Sendable, Equatable {
    case leader
    case coLeader = "co_leader"
    case member

    public var isAdmin: Bool {
        self == .leader || self == .coLeader
    }

    public var displayTitle: String {
        switch self {
        case .leader: return "Leader"
        case .coLeader: return "Co-Leader"
        case .member: return "Member"
        }
    }
}

public enum RetentionPolicy: String, Codable, CaseIterable, Sendable, Equatable {
    case off
    case hours24 = "24h"
    case days7 = "7d"

    public var displayTitle: String {
        switch self {
        case .off: return "Off (Current Only)"
        case .hours24: return "24 Hours"
        case .days7: return "7 Days"
        }
    }
}

public enum TrackingMode: String, Codable, Sendable, Equatable {
    case paused
    case passive
    case driving
}

public struct SafeZoneSnapshot: Codable, Sendable, Equatable {
    public let name: String
    public let radius: Double

    public init(name: String, radius: Double) {
        self.name = name
        self.radius = radius
    }
}

/// Encrypted end-to-end location payload sent to waymarkd.
public struct LocationPayload: Codable, Sendable, Equatable {
    public let v: Int
    public let ts: Int64
    public let lat: Double
    public let lon: Double
    public let acc: Double
    public let spd: Double
    public let crs: Double
    public let mode: TrackingMode
    public let safeZone: SafeZoneSnapshot?
    public let bat: Double?
    public let chg: Bool?

    public init(
        v: Int = 1,
        ts: Int64 = Int64(Date().timeIntervalSince1970),
        lat: Double,
        lon: Double,
        acc: Double,
        spd: Double = 0,
        crs: Double = -1,
        mode: TrackingMode,
        safeZone: SafeZoneSnapshot? = nil,
        bat: Double? = nil,
        chg: Bool? = nil
    ) {
        self.v = v
        self.ts = ts
        self.lat = lat
        self.lon = lon
        self.acc = acc
        self.spd = spd
        self.crs = crs
        self.mode = mode
        self.safeZone = safeZone
        self.bat = bat
        self.chg = chg
    }
}

/// Encrypted end-to-end member display profile.
public struct ProfilePayload: Codable, Sendable, Equatable {
    public let v: Int
    public let displayName: String
    public let accentHex: String

    public init(v: Int = 1, displayName: String, accentHex: String = "#0A84FF") {
        self.v = v
        self.displayName = displayName
        self.accentHex = accentHex
    }
}

/// Encrypted end-to-end Shared Family Place (e.g., Home).
public struct SharedPlacePayload: Codable, Sendable, Equatable {
    public let v: Int
    public let name: String
    public let lat: Double
    public let lon: Double
    public let radius: Double
    public let icon: String?

    public init(v: Int = 1, name: String, lat: Double, lon: Double, radius: Double, icon: String? = nil) {
        self.v = v
        self.name = name
        self.lat = lat
        self.lon = lon
        self.radius = max(SafeZoneRules.minimumRadiusMeters, radius)
        self.icon = icon
    }
}

/// Personal Safe Zone stored locally on the user's iPhone only (e.g., Work).
public struct PersonalSafeZone: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var lat: Double
    public var lon: Double
    public var radius: Double
    public var icon: String?

    public init(id: String = UUID().uuidString.lowercased(), name: String, lat: Double, lon: Double, radius: Double, icon: String? = nil) {
        self.id = id
        self.name = name
        self.lat = lat
        self.lon = lon
        self.radius = max(SafeZoneRules.minimumRadiusMeters, radius)
        self.icon = icon
    }
}

public enum SafeZoneIcon: String, CaseIterable, Identifiable, Codable, Sendable {
    case home
    case school
    case work
    case bus

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return "Home"
        case .school: return "School"
        case .work: return "Work"
        case .bus: return "Bus Stop"
        }
    }

    public var symbolName: String {
        switch self {
        case .home: return "house.fill"
        case .school: return "graduationcap.fill"
        case .work: return "briefcase.fill"
        case .bus: return "bus.fill"
        }
    }

    public static func resolve(_ raw: String?, isShared: Bool) -> SafeZoneIcon {
        if let raw, let matched = SafeZoneIcon(rawValue: raw) {
            return matched
        }
        return isShared ? .home : .work
    }
}

public struct MonitoredSafeZone: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let lat: Double
    public let lon: Double
    public let radius: Double
    public let isShared: Bool

    public init(id: String, name: String, lat: Double, lon: Double, radius: Double, isShared: Bool) {
        self.id = id
        self.name = name
        self.lat = lat
        self.lon = lon
        self.radius = max(SafeZoneRules.minimumRadiusMeters, radius)
        self.isShared = isShared
    }
}

public struct DecryptedMember: Identifiable, Sendable, Equatable {
    public let id: String
    public let role: MemberRole
    public let ed25519Pub: String
    public let x25519Pub: String
    public let profile: ProfilePayload
    public let location: LocationPayload?
    public let locationUpdatedAt: Date?

    public init(
        id: String,
        role: MemberRole,
        ed25519Pub: String,
        x25519Pub: String,
        profile: ProfilePayload,
        location: LocationPayload?,
        locationUpdatedAt: Date?
    ) {
        self.id = id
        self.role = role
        self.ed25519Pub = ed25519Pub
        self.x25519Pub = x25519Pub
        self.profile = profile
        self.location = location
        self.locationUpdatedAt = locationUpdatedAt
    }
}

public struct DecryptedSharedPlace: Identifiable, Sendable, Equatable {
    public let id: String
    public let payload: SharedPlacePayload
    public let updatedAt: Date

    public init(id: String, payload: SharedPlacePayload, updatedAt: Date) {
        self.id = id
        self.payload = payload
        self.updatedAt = updatedAt
    }
}

public enum PayloadCodec {
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    public static func encrypt<T: Encodable>(
        _ value: T,
        using key: FamilyKey,
        kind: PayloadKind,
        subjectID: String,
        epoch: Int
    ) throws -> String {
        let data = try encoder.encode(value)
        return try key.seal(data, kind: kind, subjectID: subjectID, epoch: epoch)
    }

    public static func decrypt<T: Decodable>(
        _ type: T.Type,
        blob: String,
        using key: FamilyKey,
        kind: PayloadKind,
        subjectID: String,
        epoch: Int
    ) throws -> T {
        let data = try key.open(blob, kind: kind, subjectID: subjectID, epoch: epoch)
        return try decoder.decode(type, from: data)
    }
}
