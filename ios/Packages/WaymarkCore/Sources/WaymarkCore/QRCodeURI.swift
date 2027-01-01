import Foundation
import SelfspaceCrypto

public enum QRCodeURIError: LocalizedError, Equatable {
    case invalidURI
    case unsupportedScheme
    case insecureServerURL
    case missingParameter(String)
    case invalidEpoch

    public var errorDescription: String? {
        switch self {
        case .invalidURI: return "Invalid Waymark link."
        case .unsupportedScheme: return "Wrong QR code type. Use Join for family invites and New Server for setup."
        case .insecureServerURL: return "Server URL must use https://."
        case .missingParameter(let name): return "QR code is missing '\(name)'."
        case .invalidEpoch: return "Invalid key epoch in invite QR code."
        }
    }
}

public struct BootstrapInvite: Sendable, Equatable {
    public let serverURL: URL
    public let token: String

    public init(serverURL: URL, token: String) {
        self.serverURL = serverURL
        self.token = token
    }
}

public struct FamilyJoinInvite: Sendable, Equatable {
    public let serverURL: URL
    public let inviteToken: String
    public let familyKey: FamilyKey
    public let epoch: Int
    public let leaderEd25519Pub: String

    public init(
        serverURL: URL,
        inviteToken: String,
        familyKey: FamilyKey,
        epoch: Int,
        leaderEd25519Pub: String
    ) {
        self.serverURL = serverURL
        self.inviteToken = inviteToken
        self.familyKey = familyKey
        self.epoch = epoch
        self.leaderEd25519Pub = leaderEd25519Pub
    }

    public static func == (lhs: FamilyJoinInvite, rhs: FamilyJoinInvite) -> Bool {
        lhs.serverURL == rhs.serverURL &&
        lhs.inviteToken == rhs.inviteToken &&
        lhs.familyKey.rawData == rhs.familyKey.rawData &&
        lhs.epoch == rhs.epoch &&
        lhs.leaderEd25519Pub == rhs.leaderEd25519Pub
    }
}

public enum QRCodeURI {
    public static func validateServerURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            throw QRCodeURIError.invalidURI
        }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && isLocal) else {
            throw QRCodeURIError.insecureServerURL
        }
        return url
    }

    public static func parseBootstrap(_ raw: String) throws -> BootstrapInvite {
        guard let comps = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              comps.scheme?.lowercased() == "waymark",
              comps.host?.lowercased() == "bootstrap" else {
            throw QRCodeURIError.unsupportedScheme
        }
        let params = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        guard let rawURL = params["url"], !rawURL.isEmpty else {
            throw QRCodeURIError.missingParameter("url")
        }
        guard let token = params["token"], !token.isEmpty else {
            throw QRCodeURIError.missingParameter("token")
        }
        let serverURL = try validateServerURL(rawURL)
        return BootstrapInvite(serverURL: serverURL, token: token)
    }

    public static func buildJoinURI(_ invite: FamilyJoinInvite) -> String {
        var comps = URLComponents()
        comps.scheme = "waymark"
        comps.host = "join"
        comps.queryItems = [
            URLQueryItem(name: "url", value: invite.serverURL.absoluteString),
            URLQueryItem(name: "invite", value: invite.inviteToken),
            URLQueryItem(name: "fk", value: invite.familyKey.base64URL),
            URLQueryItem(name: "epoch", value: String(invite.epoch)),
            URLQueryItem(name: "leader", value: invite.leaderEd25519Pub),
        ]
        return comps.string ?? ""
    }

    public static func parseJoin(_ raw: String) throws -> FamilyJoinInvite {
        guard let comps = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              comps.scheme?.lowercased() == "waymark",
              comps.host?.lowercased() == "join" else {
            throw QRCodeURIError.unsupportedScheme
        }
        let params = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        guard let rawURL = params["url"], !rawURL.isEmpty else { throw QRCodeURIError.missingParameter("url") }
        guard let inviteToken = params["invite"], !inviteToken.isEmpty else { throw QRCodeURIError.missingParameter("invite") }
        guard let fkRaw = params["fk"], !fkRaw.isEmpty else { throw QRCodeURIError.missingParameter("fk") }
        guard let epochRaw = params["epoch"], let epoch = Int(epochRaw), epoch >= 1 else { throw QRCodeURIError.invalidEpoch }
        guard let leader = params["leader"], !leader.isEmpty else { throw QRCodeURIError.missingParameter("leader") }

        let serverURL = try validateServerURL(rawURL)
        let familyKey = try FamilyKey(base64URL: fkRaw)
        return FamilyJoinInvite(
            serverURL: serverURL,
            inviteToken: inviteToken,
            familyKey: familyKey,
            epoch: epoch,
            leaderEd25519Pub: leader
        )
    }
}
