import Foundation

/// GAS版Kindle Life（スプレッドシート）への指示チャネル。
/// 実体は「連携用Googleフォーム」へのPOST。フォーム送信はOAuth不要で、
/// GAS側の onFormSubmit トリガーが即時発火して実行される。
/// （WebアプリのデプロイはGoogleがエディタでの手動操作を要求するため不採用）
///
/// 連携コード: "KL1." + base64(JSON {u: formResponseのURL, e: entryフィールドID, t: トークン})
/// — シートのメニュー「📱 Macアプリ連携」が表示する。
public struct FormBridge {
    public let postURL: URL
    public let entryKey: String
    public let token: String

    public init?(code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("KL1.") else { return nil }
        guard let data = Data(base64Encoded: String(trimmed.dropFirst(4))),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let u = json["u"], let e = json["e"], let t = json["t"],
              let url = URL(string: u),
              url.scheme == "https",
              url.host?.hasSuffix("docs.google.com") == true,
              !e.isEmpty, !t.isEmpty
        else { return nil }
        self.postURL = url
        self.entryKey = e
        self.token = t
    }

    public enum BridgeError: Error, LocalizedError {
        case rejected(Int)
        public var errorDescription: String? {
            switch self {
            case .rejected(let code):
                return "シートへの連携投稿が拒否されました（HTTP \(code)）。連携コードが古いか、連携フォームが削除された可能性があります。シートのメニュー「📱 Macアプリ連携」でコードを取り直してください。"
            }
        }
    }

    /// 指示をフォームに投稿する（fire-and-forget。実行はGAS側トリガー）
    public func send(action: String, fields: [String: String] = [:]) async throws {
        var payload: [String: Any] = ["token": token, "action": action]
        for (k, v) in fields { payload[k] = v }
        let json = String(data: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8) ?? "{}"

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = json.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""

        var r = URLRequest(url: postURL)
        r.httpMethod = "POST"
        r.timeoutInterval = 60
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = "entry.\(entryKey)=\(encoded)".data(using: .utf8)
        let (_, resp) = try await URLSession.shared.data(for: r)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw BridgeError.rejected(http.statusCode)
        }
    }

    /// 記事URLのKindle送信を指示する
    public func sendUrl(_ url: String, title: String) async throws {
        try await send(action: "sendUrl", fields: ["url": url, "title": title])
    }

    /// 疎通確認（GAS側は未知actionを無視するだけ。フォームが生きていれば2xx）
    public func ping() async throws {
        try await send(action: "ping")
    }
}
