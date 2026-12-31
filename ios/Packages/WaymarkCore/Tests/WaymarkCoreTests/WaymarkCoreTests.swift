import Foundation
import SelfspaceCrypto
import XCTest
@testable import WaymarkCore

final class WaymarkCoreTests: XCTestCase {
    func testBootstrapAndJoinQRURIs() throws {
        let bootstrap = try QRCodeURI.parseBootstrap(
            "waymark://bootstrap?url=https%3A%2F%2Fwaymark.example.com&token=abc123"
        )
        XCTAssertEqual(bootstrap.serverURL.absoluteString, "https://waymark.example.com")
        XCTAssertEqual(bootstrap.token, "abc123")

        // Reject plain HTTP on non-localhost
        XCTAssertThrowsError(try QRCodeURI.parseBootstrap(
            "waymark://bootstrap?url=http%3A%2F%2Fwaymark.example.com&token=abc123"
        ))

        let fk = FamilyKey()
        let invite = FamilyJoinInvite(
            serverURL: URL(string: "https://waymark.example.com")!,
            inviteToken: "inv_999",
            familyKey: fk,
            epoch: 2,
            leaderEd25519Pub: "leaderpub123"
        )
        let uri = QRCodeURI.buildJoinURI(invite)
        let parsed = try QRCodeURI.parseJoin(uri)
        XCTAssertEqual(parsed, invite)
    }

    func testEncryptedLocationPayloadRoundTrip() throws {
        let fk = FamilyKey()
        let loc = LocationPayload(
            ts: 1_767_200_000,
            lat: 51.5074,
            lon: -0.1278,
            acc: 25,
            spd: 12.5,
            crs: 90,
            mode: .driving,
            safeZone: nil,
            bat: 0.78,
            chg: true
        )
        let blob = try PayloadCodec.encrypt(loc, using: fk, kind: .location, subjectID: "m1", epoch: 1)
        let decoded = try PayloadCodec.decrypt(LocationPayload.self, blob: blob, using: fk, kind: .location, subjectID: "m1", epoch: 1)
        XCTAssertEqual(decoded, loc)
    }

    func testSafeZoneContainmentAndCaps() {
        let home = DecryptedSharedPlace(
            id: "home",
            payload: SharedPlacePayload(name: "Home", lat: 51.5000, lon: -0.1000, radius: 20), // clamped to minimumRadiusMeters (50m)
            updatedAt: Date()
        )
        let work = PersonalSafeZone(name: "Work", lat: 51.5200, lon: -0.1200, radius: 200)
        let zones = SafeZoneRules.combinedZones(shared: [home], personal: [work])

        XCTAssertEqual(zones.count, 2)
        XCTAssertEqual(zones[0].radius, SafeZoneRules.minimumRadiusMeters)

        let match = SafeZoneRules.containingZone(lat: 51.5005, lon: -0.1002, in: zones)
        XCTAssertEqual(match?.name, "Home")

        let outside = SafeZoneRules.containingZone(lat: 51.6000, lon: -0.2000, in: zones)
        XCTAssertNil(outside)
    }
}
