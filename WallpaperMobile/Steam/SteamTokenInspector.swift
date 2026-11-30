import Foundation

/// Asks Steam what a token actually is.
///
/// The remaining unknown in the login chain is whether the tokens the auth flow
/// hands back are `aud: ["client"]` (accepted by `CMsgClientLogon`) or
/// `aud: ["web"]` (rejected as `invalidPassword`). `ISteamUserOAuth/GetTokenDetails`
/// reports the audience and expiry of an access token and needs no credentials,
/// so the app can answer the question itself and put the answer in the log.
enum SteamTokenInspector {
    /// e.g. `aud=[client] exp=1999999999 steamid=7656...`
    static func describe(_ token: String) async -> String {
        guard !token.isEmpty else { return "空 token" }
        var components = URLComponents(string: "https://api.steampowered.com/ISteamUserOAuth/GetTokenDetails/v1/")
        components?.queryItems = [URLQueryItem(name: "access_token", value: token)]
        guard let url = components?.url else { return "URL 构造失败" }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return "HTTP \(status) 非 JSON (\(data.count)B)"
            }
            guard let payload = object["response"] as? [String: Any] else {
                let message = (object["response"] as? String) ?? "\(object)"
                return "HTTP \(status) 无 response：\(message.prefix(80))"
            }
            let aud = (payload["aud"] as? [String])?.joined(separator: ",") ?? "?"
            let exp = payload["exp"] as? Int ?? 0
            let steamID = payload["steamid"] as? String ?? "?"
            return "aud=[\(aud)] exp=\(exparyLabel(exp)) steamid=\(steamID.prefix(6))…"
        } catch {
            return "请求失败：\(error.localizedDescription)"
        }
    }

    private static func exparyLabel(_ exp: Int) -> String {
        guard exp > 0 else { return "?" }
        let date = Date(timeIntervalSince1970: TimeInterval(exp))
        let seconds = Int(date.timeIntervalSinceNow)
        return seconds > 0 ? "还有\(seconds / 60)分钟" : "已过期\(-seconds / 60)分钟"
    }
}