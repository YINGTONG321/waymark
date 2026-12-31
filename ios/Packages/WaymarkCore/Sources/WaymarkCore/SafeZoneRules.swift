import Foundation

/// Pure Safe Zone constraints matching iOS hardware geofencing (CLMonitor 20-region limit).
public enum SafeZoneRules {
    public static let maxSharedPlaces = 10
    public static let maxPersonalZones = 10
    public static let maxTotalGeofences = 20
    public static let minimumRadiusMeters: Double = 150.0
    public static let maximumRadiusMeters: Double = 2000.0

    public static func combinedZones(
        shared: [DecryptedSharedPlace],
        personal: [PersonalSafeZone]
    ) -> [MonitoredSafeZone] {
        let sharedMapped = shared.prefix(maxSharedPlaces).map {
            MonitoredSafeZone(
                id: "shared-\($0.id)",
                name: $0.payload.name,
                lat: $0.payload.lat,
                lon: $0.payload.lon,
                radius: max(minimumRadiusMeters, $0.payload.radius),
                isShared: true
            )
        }
        let personalMapped = personal.prefix(maxPersonalZones).map {
            MonitoredSafeZone(
                id: "personal-\($0.id)",
                name: $0.name,
                lat: $0.lat,
                lon: $0.lon,
                radius: max(minimumRadiusMeters, $0.radius),
                isShared: false
            )
        }
        return Array((sharedMapped + personalMapped).prefix(maxTotalGeofences))
    }

    public static func containingZone(
        lat: Double,
        lon: Double,
        in zones: [MonitoredSafeZone]
    ) -> MonitoredSafeZone? {
        zones
            .map { ($0, distanceMeters(lat1: lat, lon1: lon, lat2: $0.lat, lon2: $0.lon)) }
            .filter { $0.1 <= $0.0.radius }
            .min(by: { $0.1 < $1.1 })?
            .0
    }

    /// Great-circle Haversine distance in meters.
    public static func distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) +
            cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) *
            sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(1 - a))
        return r * c
    }
}
