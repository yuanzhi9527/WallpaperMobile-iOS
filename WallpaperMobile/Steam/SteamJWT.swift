import Foundation

/// Reads the claims of a Steam token without any network call.
///
/// Steam's tokens are JWTs, so the two facts we have been unable to observe are
/// sitting right there in the payload:
///   * `aud` — whether the token is meant for the CM client (`client`) or only
///     for the website (`web`); a web token is rejected by `CMsgClientLogon` as
///     `invalidPassword`.
///   * `sub` — the owning SteamID, which the token exchange needs.
enum SteamJWT {
    /// Decodes the payload segment. Returns nil when the value is not a JWT.
    static func claims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    /// `aud=[client] sub=7656… iss=steam` or a short reason why it failed.
    static func summary(_ token: String) -> String {
        guard let payload = claims(token) else { return "无法解析（不是 JWT）" }
        let audience: String
        if let list = payload["aud"] as? [String] {
            audience = list.joined(separator: ",")
        } else if let single = payload["aud"] as? String {
            audience = single
        } else {
            audience = "?"
        }
        let subject = payload["sub"] as? String ?? "?"
        let issuer = payload["iss"] as? String ?? "?"
        return "aud=[\(audience)] sub=\(subject) iss=\(issuer)"
    }

    /// SteamID from the `sub` claim, used when the auth response did not carry it.
    static func steamID(_ token: String) -> UInt64 {
        guard let payload = claims(token), let subject = payload["sub"] as? String else { return 0 }
        return UInt64(subject) ?? 0
    }
}