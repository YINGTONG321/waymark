import CryptoKit
import Foundation
import XCTest
@testable import SelfspaceCrypto

final class SelfspaceCryptoTests: XCTestCase {
    func testFamilyKeyAEADAndAADBinding() throws {
        let key = FamilyKey()
        let plaintext = Data("{\"lat\":51.5074,\"lon\":-0.1278}".utf8)

        let sealed = try key.seal(plaintext, kind: .location, subjectID: "member-1", epoch: 1)
        let opened = try key.open(sealed, kind: .location, subjectID: "member-1", epoch: 1)
        XCTAssertEqual(opened, plaintext)

        // Swapping member ID, kind, or epoch must fail authentication
        XCTAssertThrowsError(try key.open(sealed, kind: .location, subjectID: "member-2", epoch: 1))
        XCTAssertThrowsError(try key.open(sealed, kind: .location, subjectID: "member-1", epoch: 2))
        XCTAssertThrowsError(try key.open(sealed, kind: .profile, subjectID: "member-1", epoch: 1))
    }

    func testKeyWrapUnwrapForRotation() throws {
        let recipient = DeviceIdentity()
        let newFamilyKey = FamilyKey()

        let envelope = try KeyWrapper.wrap(
            familyKey: newFamilyKey,
            recipientX25519PubBase64URL: recipient.x25519PublicKeyBase64URL,
            recipientMemberID: "member-42",
            newEpoch: 3
        )

        let unwrapped = try KeyWrapper.unwrap(
            envelopeBase64URL: envelope,
            recipientPrivateKey: recipient.agreementPrivateKey,
            recipientMemberID: "member-42",
            epoch: 3
        )
        XCTAssertEqual(unwrapped.rawData, newFamilyKey.rawData)

        // Wrong epoch or wrong member ID must fail
        XCTAssertThrowsError(try KeyWrapper.unwrap(
            envelopeBase64URL: envelope,
            recipientPrivateKey: recipient.agreementPrivateKey,
            recipientMemberID: "member-42",
            epoch: 4
        ))
    }

    func testRecoveryKeyRoundTripAndVaultSeal() throws {
        let rec = RecoveryKey()
        let formatted = rec.formattedString
        XCTAssertTrue(formatted.hasPrefix("WMK-"))

        let parsed = try RecoveryKey(formatted: formatted.lowercased())
        XCTAssertEqual(parsed.seed, rec.seed)
        XCTAssertEqual(
            parsed.signingPrivateKey.publicKey.rawRepresentation,
            rec.signingPrivateKey.publicKey.rawRepresentation
        )

        let fk = FamilyKey()
        let vault = try rec.sealFamilyKey(fk, epoch: 2)
        let restored = try parsed.openFamilyKey(vault, epoch: 2)
        XCTAssertEqual(restored.rawData, fk.rawData)
    }

    func testRequestSigningVerifiesAgainstEd25519() throws {
        let id = DeviceIdentity()
        let body = Data("{\"blob\":\"abc\"}".utf8)
        let headers = try RequestSigner.sign(
            privateKey: id.signingPrivateKey,
            method: "PUT",
            requestURI: "/v1/members/me/location",
            body: body
        )
        let canonical = RequestSigner.canonicalPayload(
            method: "PUT",
            requestURI: "/v1/members/me/location",
            timestamp: headers.timestamp,
            nonce: headers.nonce,
            body: body
        )
        let sig = try Base64URL.decode(headers.signature)
        XCTAssertTrue(id.signingPrivateKey.publicKey.isValidSignature(sig, for: canonical))
    }
}
