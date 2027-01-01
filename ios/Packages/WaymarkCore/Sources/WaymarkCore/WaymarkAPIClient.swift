import Foundation
import SelfspaceCrypto

public enum WaymarkAPIError: LocalizedError, Equatable {
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case staleKeyEpoch
    case unauthorized

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid server URL."
        case .httpError(let statusCode, let message): return "Server error (\(statusCode)): \(message)"
        case .staleKeyEpoch: return "Family key updated. Please refresh."
        case .unauthorized: return "Unauthorized or expired token."
        }
    }
}

public struct ServerMemberDTO: Codable, Sendable, Equatable {
    public let id: String
    public let role: MemberRole
    public let ed25519Pub: String
    public let x25519Pub: String
    public let profileBlob: String
    public let profileEpoch: Int
    public let locationBlob: String?
    public let locationEpoch: Int?
    public let locationUpdatedAt: Int64?
}

public struct ServerWrappedKeyDTO: Codable, Sendable, Equatable {
    public let epoch: Int
    public let blob: String
}

public struct ServerSharedPlaceDTO: Codable, Sendable, Equatable {
    public let id: String
    public let blob: String
    public let keyEpoch: Int
    public let updatedAt: Int64
}

public struct FamilyStateDTO: Codable, Sendable, Equatable {
    public let epoch: Int
    public let retention: RetentionPolicy
    public let members: [ServerMemberDTO]
    public let sharedPlaces: [ServerSharedPlaceDTO]
    public let wrappedKey: ServerWrappedKeyDTO?
}

public struct BootstrapResponseDTO: Codable, Sendable {
    public let memberId: String
    public let role: MemberRole
    public let epoch: Int
}

public struct RecoveryClaimResponseDTO: Codable, Sendable {
    public let memberId: String
    public let role: MemberRole
    public let epoch: Int
    public let recoveryBlob: String
}

public struct CreateInviteResponseDTO: Codable, Sendable {
    public let token: String
    public let expiresAt: Int64
    public let epoch: Int
}

public struct JoinResponseDTO: Codable, Sendable {
    public let memberId: String
    public let role: MemberRole
    public let epoch: Int
}

public struct ServerEventDTO: Codable, Sendable {
    public let type: String
    public let epoch: Int?
    public let actorId: String?
}

public final class WaymarkAPIClient: Sendable {
    public let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func bootstrap(
        token: String,
        identity: DeviceIdentity,
        recoveryKey: RecoveryKey,
        familyKey: FamilyKey,
        profile: ProfilePayload
    ) async throws -> BootstrapResponseDTO {
        let profileBlob = try PayloadCodec.encrypt(
            profile,
            using: familyKey,
            kind: .profile,
            subjectID: identity.ed25519PublicKeyBase64URL,
            epoch: 1
        )
        let recoveryBlob = try recoveryKey.sealFamilyKey(familyKey, epoch: 1)
        let recoveryPub = Base64URL.encode(recoveryKey.signingPrivateKey.publicKey.rawRepresentation)

        struct Req: Encodable {
            let token: String
            let ed25519Pub: String
            let x25519Pub: String
            let recoveryPubKey: String
            let recoveryBlob: String
            let profileBlob: String
        }
        let body = try JSONEncoder().encode(Req(
            token: token,
            ed25519Pub: identity.ed25519PublicKeyBase64URL,
            x25519Pub: identity.x25519PublicKeyBase64URL,
            recoveryPubKey: recoveryPub,
            recoveryBlob: recoveryBlob,
            profileBlob: profileBlob
        ))
        return try await sendJSON(method: "POST", path: "/v1/bootstrap", body: body)
    }

    public func claimRecovery(
        recoveryKey: RecoveryKey,
        newIdentity: DeviceIdentity
    ) async throws -> RecoveryClaimResponseDTO {
        struct Req: Encodable {
            let ed25519Pub: String
            let x25519Pub: String
            let profileBlob: String
        }
        let body = try JSONEncoder().encode(Req(
            ed25519Pub: newIdentity.ed25519PublicKeyBase64URL,
            x25519Pub: newIdentity.x25519PublicKeyBase64URL,
            profileBlob: ""
        ))
        let headers = try RequestSigner.sign(
            privateKey: recoveryKey.signingPrivateKey,
            method: "POST",
            requestURI: "/v1/recovery/claim",
            body: body
        )
        return try await sendJSON(
            method: "POST",
            path: "/v1/recovery/claim",
            body: body,
            extraHeaders: [
                "X-Waymark-Timestamp": headers.timestamp,
                "X-Waymark-Nonce": headers.nonce,
                "X-Waymark-Signature": headers.signature,
            ]
        )
    }

    public func join(
        invite: FamilyJoinInvite,
        identity: DeviceIdentity,
        profile: ProfilePayload
    ) async throws -> JoinResponseDTO {
        let profileBlob = try PayloadCodec.encrypt(
            profile,
            using: invite.familyKey,
            kind: .profile,
            subjectID: identity.ed25519PublicKeyBase64URL,
            epoch: invite.epoch
        )
        struct Req: Encodable {
            let token: String
            let ed25519Pub: String
            let x25519Pub: String
            let profileBlob: String
            let profileEpoch: Int
        }
        let body = try JSONEncoder().encode(Req(
            token: invite.inviteToken,
            ed25519Pub: identity.ed25519PublicKeyBase64URL,
            x25519Pub: identity.x25519PublicKeyBase64URL,
            profileBlob: profileBlob,
            profileEpoch: invite.epoch
        ))
        return try await sendJSON(method: "POST", path: "/v1/join", body: body)
    }

    public func createInvite(memberID: String, identity: DeviceIdentity) async throws -> CreateInviteResponseDTO {
        try await sendSignedJSON(method: "POST", path: "/v1/invites", body: Data(), memberID: memberID, identity: identity)
    }

    public func fetchFamilyState(memberID: String, identity: DeviceIdentity) async throws -> FamilyStateDTO {
        try await sendSignedJSON(method: "GET", path: "/v1/family/state", body: Data(), memberID: memberID, identity: identity)
    }

    public func updateRetention(
        _ retention: RetentionPolicy,
        memberID: String,
        identity: DeviceIdentity
    ) async throws {
        struct Req: Encodable { let retention: RetentionPolicy }
        let body = try JSONEncoder().encode(Req(retention: retention))
        try await sendSignedNoContent(method: "PUT", path: "/v1/family/config", body: body, memberID: memberID, identity: identity)
    }

    public func uploadLocation(
        blob: String,
        keyEpoch: Int,
        memberID: String,
        identity: DeviceIdentity
    ) async throws {
        struct Req: Encodable { let blob: String; let keyEpoch: Int }
        let body = try JSONEncoder().encode(Req(blob: blob, keyEpoch: keyEpoch))
        try await sendSignedNoContent(method: "PUT", path: "/v1/members/me/location", body: body, memberID: memberID, identity: identity)
    }

    public func updateProfile(
        blob: String,
        keyEpoch: Int,
        memberID: String,
        identity: DeviceIdentity
    ) async throws {
        struct Req: Encodable { let blob: String; let keyEpoch: Int }
        let body = try JSONEncoder().encode(Req(blob: blob, keyEpoch: keyEpoch))
        try await sendSignedNoContent(method: "PUT", path: "/v1/members/me/profile", body: body, memberID: memberID, identity: identity)
    }

    public func upsertPlace(
        placeID: String,
        blob: String,
        keyEpoch: Int,
        memberID: String,
        identity: DeviceIdentity
    ) async throws {
        struct Req: Encodable { let blob: String; let keyEpoch: Int }
        let body = try JSONEncoder().encode(Req(blob: blob, keyEpoch: keyEpoch))
        try await sendSignedNoContent(method: "PUT", path: "/v1/places/\(placeID)", body: body, memberID: memberID, identity: identity)
    }

    public func deletePlace(placeID: String, memberID: String, identity: DeviceIdentity) async throws {
        try await sendSignedNoContent(method: "DELETE", path: "/v1/places/\(placeID)", body: Data(), memberID: memberID, identity: identity)
    }

    public func updateRole(targetID: String, role: MemberRole, memberID: String, identity: DeviceIdentity) async throws {
        struct Req: Encodable { let role: MemberRole }
        let body = try JSONEncoder().encode(Req(role: role))
        try await sendSignedNoContent(method: "PUT", path: "/v1/members/\(targetID)/role", body: body, memberID: memberID, identity: identity)
    }

    public func rotateKey(
        removeMemberID: String?,
        newEpoch: Int,
        wrappedKeys: [String: String],
        recoveryBlob: String?,
        reencryptedPlaces: [String: String],
        memberID: String,
        identity: DeviceIdentity
    ) async throws {
        struct Req: Encodable {
            let removeMemberId: String
            let newEpoch: Int
            let wrappedKeys: [String: String]
            let recoveryBlob: String?
            let reencryptedPlaces: [String: String]
        }
        let body = try JSONEncoder().encode(Req(
            removeMemberId: removeMemberID ?? "",
            newEpoch: newEpoch,
            wrappedKeys: wrappedKeys,
            recoveryBlob: recoveryBlob,
            reencryptedPlaces: reencryptedPlaces
        ))
        try await sendSignedNoContent(method: "POST", path: "/v1/family/rotate-key", body: body, memberID: memberID, identity: identity)
    }

    /// Streams live Server-Sent Events while the map is open in the foreground.
    public func streamEvents(memberID: String, identity: DeviceIdentity) -> AsyncThrowingStream<ServerEventDTO, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let req = try signedRequest(method: "GET", path: "/v1/events", body: Data(), memberID: memberID, identity: identity)
                    let (bytes, response) = try await session.bytes(for: req)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        throw WaymarkAPIError.unauthorized
                    }
                    let decoder = JSONDecoder()
                    for try await line in bytes.lines {
                        if line.hasPrefix("data: ") {
                            let jsonStr = String(line.dropFirst(6))
                            if let data = jsonStr.data(using: .utf8),
                               let event = try? decoder.decode(ServerEventDTO.self, from: data) {
                                continuation.yield(event)
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func signedRequest(
        method: String,
        path: String,
        body: Data,
        memberID: String,
        identity: DeviceIdentity
    ) throws -> URLRequest {
        let headers = try RequestSigner.sign(
            privateKey: identity.signingPrivateKey,
            method: method,
            requestURI: path,
            body: body
        )
        return try buildRequest(
            method: method,
            path: path,
            body: body,
            extraHeaders: [
                "X-Waymark-Member": memberID,
                "X-Waymark-Timestamp": headers.timestamp,
                "X-Waymark-Nonce": headers.nonce,
                "X-Waymark-Signature": headers.signature,
            ]
        )
    }

    private func buildRequest(
        method: String,
        path: String,
        body: Data,
        extraHeaders: [String: String] = [:]
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw WaymarkAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if !body.isEmpty {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        return req
    }

    private func sendJSON<T: Decodable>(
        method: String,
        path: String,
        body: Data,
        extraHeaders: [String: String] = [:]
    ) async throws -> T {
        let req = try buildRequest(method: method, path: path, body: body, extraHeaders: extraHeaders)
        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func sendSignedJSON<T: Decodable>(
        method: String,
        path: String,
        body: Data,
        memberID: String,
        identity: DeviceIdentity
    ) async throws -> T {
        let req = try signedRequest(method: method, path: path, body: body, memberID: memberID, identity: identity)
        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func sendSignedNoContent(
        method: String,
        path: String,
        body: Data,
        memberID: String,
        identity: DeviceIdentity
    ) async throws {
        let req = try signedRequest(method: method, path: path, body: body, memberID: memberID, identity: identity)
        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw WaymarkAPIError.httpError(statusCode: 0, message: "Invalid response")
        }
        if (200...299).contains(http.statusCode) { return }
        if http.statusCode == 401 { throw WaymarkAPIError.unauthorized }
        if http.statusCode == 409 { throw WaymarkAPIError.staleKeyEpoch }
        let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
        throw WaymarkAPIError.httpError(statusCode: http.statusCode, message: msg)
    }
}
