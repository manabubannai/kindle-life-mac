import Foundation

/// GAS版Kindle Life（スプレッドシート）のWebアプリと話すクライアント。
/// Google OAuthを持たず、ユーザー自身がデプロイしたWebアプリURL + トークンだけで接続する。
public struct BridgeClient {
    public let endpoint: URL
    public let token: String

    public init?(urlString: String, token: String) {
        guard let u = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              u.scheme == "https",
              u.host?.hasSuffix("script.google.com") == true,
              !token.isEmpty
        else { return nil }
        self.endpoint = u
        self.token = token
    }

    public enum BridgeError: Error, LocalizedError {
        case badResponse(String)
        case remote(String)
        public var errorDescription: String? {
            switch self {
            case .badResponse(let s):
                if s.contains("<html") || s.contains("<!DOCTYPE") {
                    return "WebアプリのURLが正しくないか、デプロイされていません（シートのメニュー「📱 Macアプリ連携」を確認）"
                }
                return "連携先の応答を読み取れませんでした: \(s.prefix(120))"
            case .remote(let m):
                return m
            }
        }
    }

    private func call(_ action: String, _ extra: [String: String] = [:]) async throws -> [String: Any] {
        var body: [String: Any] = ["action": action, "token": token]
        for (k, v) in extra { body[k] = v }
        var r = URLRequest(url: endpoint)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        r.timeoutInterval = 300  // sendUrlは記事取得+送信で時間がかかる
        // GASのPOSTは302で結果ページへ転送される。URLSessionは302でGETに切り替えて追従する（GASの想定通り）
        let (data, _) = try await URLSession.shared.data(for: r)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BridgeError.badResponse(String(data: data, encoding: .utf8) ?? "")
        }
        return json
    }

    /// 初回接続: このトークンをGAS側に登録する（登録済みなら照合のみ）
    public func initialize() async throws {
        let res = try await call("init")
        guard res["ok"] as? Bool == true else {
            throw BridgeError.remote(res["error"] as? String ?? "連携の初期化に失敗しました")
        }
    }

    public func ping() async throws -> String {
        let res = try await call("ping")
        guard res["ok"] as? Bool == true else {
            throw BridgeError.remote(res["error"] as? String ?? "接続できませんでした")
        }
        return res["version"] as? String ?? "?"
    }

    /// 記事URLをKindleへ送信。成功時は確定した書名を返す
    public func sendUrl(_ url: String, title: String) async throws -> String {
        let res = try await call("sendUrl", ["url": url, "title": title])
        guard res["ok"] as? Bool == true else {
            throw BridgeError.remote(res["error"] as? String ?? "送信に失敗しました")
        }
        return res["title"] as? String ?? title
    }
}
