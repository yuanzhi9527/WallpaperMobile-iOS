import Foundation

/// Turns a refresh token into a token `CMsgClientLogon` accepts.
///
/// Two transports do the same thing:
///   1. `IAuthenticationService/GenerateAccessTokenForApp` over HTTPS — no CM
///      envelope involved, so a failure here is Steam's own answer.
///   2. the same method as a CM unified call, used when the HTTPS path is blocked.
///
/// The CM path previously failed with "没有访问权限", which is why the HTTPS
/// variant exists as the primary route.
enum SteamTokenExchanger {
    enum ExchangeError: LocalizedError {
        case badURL
        case http(Int, String)
        case denied(String)
        case empty

        var errorDescription: String? {
            switch self {
            case .badURL: return "交换地址构造失败。"
            case .http(let code, let body): return "交换失败 HTTP \(code)：\(body.prefix(120))"
            case .denied(let reason): return "Steam 拒绝交换：\(reason)"
            case .empty: return "Steam 没有返回 access token。"
            }
        }
    }

    /// - Returns: a token whose audience is `client`, ready for `CMsgClientLogon`.
    static func exchange(refreshToken: String, steamID: UInt64) async throws -> String {
        guard var components = URLComponents(string:
            "https://api.steampowered.com/IAuthenticationService/GenerateAccessTokenForApp/v1/") else {
            throw ExchangeError.badURL
        }
        components.queryItems = [
            URLQueryItem(name: "access_token", value: refreshToken),
            URLQueryItem(name: "steamid", value: String(steamID)),
            URLQueryItem(name: "renewal_type", value: "0")
        ]
        guard let url = components.url else { throw ExchangeError.badURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data()

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw ExchangeError.http(status, text)
        }
        guard let payload = object["response"] as? [String: Any] else {
            let reason = (object["reason"] as? String) ?? "\(object)"
            throw ExchangeError.denied(reason)
        }
        guard let token = payload["access_token"] as? String, !token.isEmpty else {
            throw ExchangeError.empty
        }
        return token
    }
}