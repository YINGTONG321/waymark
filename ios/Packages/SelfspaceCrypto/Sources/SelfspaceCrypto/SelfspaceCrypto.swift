import CryptoKit
import Foundation

public enum SelfspaceCryptoError: Error, Equatable {
    case invalidBase64URL
    case invalidKeyLength
    case invalidCiphertext
    case invalidRecoveryKey
    case signatureFailed
}

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ string: String) throws -> Data {
        var s = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem > 0 {
            s.append(String(repeating: "=", count: 4 - rem))
        }
        guard let data = Data(base64Encoded: s) else {
            throw SelfspaceCryptoError.invalidBase64URL
        }
        return data
    }
}

public enum PayloadKind: String, Sendable {
    case location
    case profile
    case place
    case recovery
}

/// Device-bound cryptographic identity (Ed25519 for API request auth, X25519 for key-rotation envelopes).
public struct DeviceIdentity: Sendable {
    public let signingPrivateKey: Curve25519.Signing.PrivateKey
    public let agreementPrivateKey: Curve25519.KeyAgreement.PrivateKey

    public init() {
        self.signingPrivateKey = Curve25519.Signing.PrivateKey()
        self.agreementPrivateKey = Curve25519.KeyAgreement.PrivateKey()
    }

    public init(signingRaw: Data, agreementRaw: Data) throws {
        guard signingRaw.count == 32, agreementRaw.count == 32 else {
            throw SelfspaceCryptoError.invalidKeyLength
        }
        self.signingPrivateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: signingRaw)
        self.agreementPrivateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: agreementRaw)
    }

    public var ed25519PublicKeyBase64URL: String {
        Base64URL.encode(signingPrivateKey.publicKey.rawRepresentation)
    }

    public var x25519PublicKeyBase64URL: String {
        Base64URL.encode(agreementPrivateKey.publicKey.rawRepresentation)
    }
}

/// Shared 256-bit Family Key used for ChaCha20-Poly1305 AEAD encryption of all family payloads.
public struct FamilyKey: Sendable {
    public let symmetricKey: SymmetricKey

    public init() {
        self.symmetricKey = SymmetricKey(size: .bits256)
    }

    public init(rawData: Data) throws {
        guard rawData.count == 32 else {
            throw SelfspaceCryptoError.invalidKeyLength
        }
        self.symmetricKey = SymmetricKey(data: rawData)
    }

    public init(base64URL: String) throws {
        let raw = try Base64URL.decode(base64URL)
        try self.init(rawData: raw)
    }

    public var rawData: Data {
        symmetricKey.withUnsafeBytes { Data($0) }
    }

    public var base64URL: String {
        Base64URL.encode(rawData)
    }

    public static func makeAAD(kind: PayloadKind, subjectID: String, epoch: Int) -> Data {
        Data("waymark-v1|\(kind.rawValue)|\(subjectID)|\(epoch)".utf8)
    }

    public func seal(_ plaintext: Data, kind: PayloadKind, subjectID: String, epoch: Int) throws -> String {
        let aad = Self.makeAAD(kind: kind, subjectID: subjectID, epoch: epoch)
        let box = try ChaChaPoly.seal(plaintext, using: symmetricKey, authenticating: aad)
        return Base64URL.encode(box.combined)
    }

    public func open(_ ciphertextBase64URL: String, kind: PayloadKind, subjectID: String, epoch: Int) throws -> Data {
        let combined = try Base64URL.decode(ciphertextBase64URL)
        guard combined.count >= 28 else {
            throw SelfspaceCryptoError.invalidCiphertext
        }
        let box = try ChaChaPoly.SealedBox(combined: combined)
        let aad = Self.makeAAD(kind: kind, subjectID: subjectID, epoch: epoch)
        return try ChaChaPoly.open(box, using: symmetricKey, authenticating: aad)
    }
}

/// Ephemeral X25519 + HKDF-SHA256 + ChaCha20-Poly1305 key wrapping for forward-secure key rotation.
public enum KeyWrapper {
    private static let salt = Data("waymark-keywrap-v1".utf8)

    public static func wrap(
        familyKey: FamilyKey,
        recipientX25519PubBase64URL: String,
        recipientMemberID: String,
        newEpoch: Int
    ) throws -> String {
        let pubBytes = try Base64URL.decode(recipientX25519PubBase64URL)
        guard pubBytes.count == 32 else { throw SelfspaceCryptoError.invalidKeyLength }
        let recipientPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: pubBytes)

        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: recipientPub)
        let info = Data("\(recipientMemberID)|\(newEpoch)".utf8)
        let wrapKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )

        let box = try ChaChaPoly.seal(familyKey.rawData, using: wrapKey, authenticating: info)
        var envelope = Data()
        envelope.append(ephemeral.publicKey.rawRepresentation)
        envelope.append(box.combined)
        return Base64URL.encode(envelope)
    }

    public static func unwrap(
        envelopeBase64URL: String,
        recipientPrivateKey: Curve25519.KeyAgreement.PrivateKey,
        recipientMemberID: String,
        epoch: Int
    ) throws -> FamilyKey {
        let envelope = try Base64URL.decode(envelopeBase64URL)
        guard envelope.count >= 32 + 28 else {
            throw SelfspaceCryptoError.invalidCiphertext
        }
        let ephPubRaw = envelope.prefix(32)
        let combinedBox = envelope.dropFirst(32)

        let ephPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephPubRaw)
        let shared = try recipientPrivateKey.sharedSecretFromKeyAgreement(with: ephPub)
        let info = Data("\(recipientMemberID)|\(epoch)".utf8)
        let wrapKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )

        let box = try ChaChaPoly.SealedBox(combined: combinedBox)
        let keyBytes = try ChaChaPoly.open(box, using: wrapKey, authenticating: info)
        return try FamilyKey(rawData: keyBytes)
    }
}

/// Stateless Ed25519 HTTP request signer matching waymarkd's canonical verification format.
public enum RequestSigner {
    public struct Headers: Sendable {
        public let timestamp: String
        public let nonce: String
        public let signature: String
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func canonicalPayload(
        method: String,
        requestURI: String,
        timestamp: String,
        nonce: String,
        body: Data
    ) -> Data {
        Data("\(method)\n\(requestURI)\n\(timestamp)\n\(nonce)\n\(sha256Hex(body))".utf8)
    }

    public static func sign(
        privateKey: Curve25519.Signing.PrivateKey,
        method: String,
        requestURI: String,
        body: Data,
        now: Date = Date(),
        nonce: String? = nil
    ) throws -> Headers {
        let ts = String(Int64(now.timeIntervalSince1970))
        let n = nonce ?? randomHex(byteCount: 16)
        let payload = canonicalPayload(method: method, requestURI: requestURI, timestamp: ts, nonce: n, body: body)
        let sig = try privateKey.signature(for: payload)
        return Headers(timestamp: ts, nonce: n, signature: Base64URL.encode(sig))
    }

    public static func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        for i in bytes.indices {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Printable Crockford Base32 Recovery Key for restoring Family Leader access if the Leader's phone is lost.
public struct RecoveryKey: Sendable {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let salt = Data("waymark-recovery-v1".utf8)

    public let seed: Data

    public init() {
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in bytes.indices {
            bytes[i] = UInt8.random(in: 0...255)
        }
        self.seed = Data(bytes)
    }

    public init(formatted: String) throws {
        let cleaned = formatted
            .uppercased()
            .replacingOccurrences(of: "WMK-", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "O", with: "0")
            .replacingOccurrences(of: "I", with: "1")
            .replacingOccurrences(of: "L", with: "1")

        let decoded = try Self.decodeBase32(cleaned)
        guard decoded.count == 32 else {
            throw SelfspaceCryptoError.invalidRecoveryKey
        }
        self.seed = decoded
    }

    public var formattedString: String {
        let raw = Self.encodeBase32(seed)
        var groups: [String] = []
        var idx = raw.startIndex
        while idx < raw.endIndex {
            let next = raw.index(idx, offsetBy: 4, limitedBy: raw.endIndex) ?? raw.endIndex
            groups.append(String(raw[idx..<next]))
            idx = next
        }
        return "WMK-" + groups.joined(separator: "-")
    }

    public var signingPrivateKey: Curve25519.Signing.PrivateKey {
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: seed),
            salt: Self.salt,
            info: Data("waymark-recovery-sign-v1".utf8),
            outputByteCount: 32
        )
        let raw = derived.withUnsafeBytes { Data($0) }
        return try! Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    }

    public var wrapKey: SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: seed),
            salt: Self.salt,
            info: Data("waymark-recovery-wrap-v1".utf8),
            outputByteCount: 32
        )
    }

    public func sealFamilyKey(_ familyKey: FamilyKey, epoch: Int) throws -> String {
        let aad = FamilyKey.makeAAD(kind: .recovery, subjectID: "leader-recovery", epoch: epoch)
        let box = try ChaChaPoly.seal(familyKey.rawData, using: wrapKey, authenticating: aad)
        return Base64URL.encode(box.combined)
    }

    public func openFamilyKey(_ recoveryBlobBase64URL: String, epoch: Int) throws -> FamilyKey {
        let combined = try Base64URL.decode(recoveryBlobBase64URL)
        let box = try ChaChaPoly.SealedBox(combined: combined)
        let aad = FamilyKey.makeAAD(kind: .recovery, subjectID: "leader-recovery", epoch: epoch)
        let raw = try ChaChaPoly.open(box, using: wrapKey, authenticating: aad)
        return try FamilyKey(rawData: raw)
    }

    private static func encodeBase32(_ data: Data) -> String {
        var output = ""
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                bitsLeft -= 5
                let index = Int((buffer >> bitsLeft) & 0x1F)
                output.append(alphabet[index])
            }
        }
        if bitsLeft > 0 {
            let index = Int((buffer << (5 - bitsLeft)) & 0x1F)
            output.append(alphabet[index])
        }
        return output
    }

    private static func decodeBase32(_ string: String) throws -> Data {
        var lookup: [Character: UInt32] = [:]
        for (i, ch) in alphabet.enumerated() {
            lookup[ch] = UInt32(i)
        }
        var output = Data()
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for ch in string {
            guard let val = lookup[ch] else {
                throw SelfspaceCryptoError.invalidRecoveryKey
            }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                output.append(UInt8((buffer >> bitsLeft) & 0xFF))
            }
        }
        return output
    }
}
