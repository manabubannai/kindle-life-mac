import Foundation

public enum AIProviderKind: String, CaseIterable, Identifiable {
    case gemini
    case claude
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gemini: return "Gemini（Google）"
        case .claude: return "Claude（Anthropic）"
        }
    }

    public var defaultModel: String {
        switch self {
        // "-latest" エイリアス = 常に最新の安定版を指す（固有IDは廃止で404になるため使わない）
        case .gemini: return "gemini-flash-latest"
        case .claude: return "claude-sonnet-5"
        }
    }

    public var keychainAccount: String {
        switch self {
        case .gemini: return "gemini-api-key"
        case .claude: return "claude-api-key"
        }
    }
}

public struct AIRequest {
    public var system: String
    public var user: String
    /// Web検索を許可する（Gemini: Google検索グラウンディング。Claudeは現状未対応で無視）
    public var useSearch: Bool
    public init(system: String, user: String, useSearch: Bool = false) {
        self.system = system
        self.user = user
        self.useSearch = useSearch
    }
}

public enum AIError: Error, LocalizedError {
    case noAPIKey
    case http(Int, String)
    case badResponse(String)

    public var errorDescription: String? {
        switch self {
        case .noAPIKey:
            return "APIキーが未設定です。設定タブでキーを貼り付けてください。"
        case .http(let code, let body):
            if code == 401 || code == 403 { return "APIキーが無効です（HTTP \(code)）。設定タブでキーを確認してください。" }
            if code == 429 { return "利用制限に達しました（HTTP 429）。しばらく待って再実行してください。詳細: \(body.prefix(300))" }
            return "AIサービスがエラーを返しました（HTTP \(code)）: \(body.prefix(200))"
        case .badResponse(let m):
            return "AIの応答を読み取れませんでした: \(m.prefix(200))"
        }
    }
}

/// Gemini / Claude を切り替えられる薄いRESTクライアント（依存ゼロ・URLSessionのみ）
public struct AIClient {
    public var kind: AIProviderKind
    public var model: String
    public var apiKey: String

    public init(kind: AIProviderKind, model: String, apiKey: String) {
        self.kind = kind
        self.model = model.isEmpty ? kind.defaultModel : model
        self.apiKey = apiKey
    }

    public func generate(_ req: AIRequest) async throws -> String {
        guard !apiKey.isEmpty else { throw AIError.noAPIKey }
        switch kind {
        case .gemini: return try await generateGemini(req)
        case .claude: return try await generateClaude(req)
        }
    }

    // MARK: Gemini

    private func generateGemini(_ req: AIRequest) async throws -> String {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 240  // 検索グラウンディング併用時は応答に数分かかることがある
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        var body: [String: Any] = [
            "system_instruction": ["parts": [["text": req.system]]],
            "contents": [["role": "user", "parts": [["text": req.user]]]]
        ]
        if req.useSearch {
            body["tools"] = [["google_search": [String: String]()]]
        }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: r)
        try Self.checkHTTP(data, resp)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]]
        else {
            throw AIError.badResponse(String(data: data, encoding: .utf8) ?? "")
        }
        let text = parts.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else {
            // 原因調査のため応答の生データを添える（finishReason等が読める）
            throw AIError.badResponse("応答にテキストがありません: " + (String(data: data, encoding: .utf8) ?? "").prefix(500))
        }
        return text
    }

    // MARK: Claude

    private func generateClaude(_ req: AIRequest) async throws -> String {
        let url = URL(string: "https://api.anthropic.com/v1/messages")!
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 240
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "system": req.system,
            "messages": [["role": "user", "content": req.user]]
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: r)
        try Self.checkHTTP(data, resp)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]]
        else {
            throw AIError.badResponse(String(data: data, encoding: .utf8) ?? "")
        }
        let text = content.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw AIError.badResponse("empty content") }
        return text
    }

    private static func checkHTTP(_ data: Data, _ resp: URLResponse) throws {
        guard let http = resp as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw AIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }
}
