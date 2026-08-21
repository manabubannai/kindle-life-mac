import Foundation

/// Web版ノートブック（read.amazon.co.jp/notebook）から吸い出したJSONの読み込み。
///
/// なぜ要るか:
///   My Clippings.txt は出版社のコピー上限に当たると、本文が
///   "<You have reached the clipping limit for this item>" に丸ごと差し替わって出てくる。
///   同じハイライトがWeb版ノートブックには本文つきで残っているので、そこから穴を埋める。
///   （Send to Kindle で送ったパーソナルドキュメントはノートブックに同期されないので埋まらない）
///
/// JSONの形（corpus/pipeline/fetch_notebook.js の出力）:
///   {"source":"...","books":[{"asin":"","title":"","author":"","items":[{"loc":123,"page":null,"text":"","note":""}]}]}
public struct NotebookIndex {
    /// 正規化タイトル → [位置No.: 本文]
    private var byTitle: [String: [Int: String]] = [:]

    public var isEmpty: Bool { byTitle.isEmpty }
    public var bookCount: Int { byTitle.count }
    public var itemCount: Int { byTitle.values.reduce(0) { $0 + $1.count } }

    /// 位置No. は端末側とWeb側で±数のずれがあるため、近傍を許容して引く
    public static let locTolerance = 3

    public func text(title: String, loc: Int?) -> String? {
        guard let loc, let table = byTitle[NotebookIndex.normalize(title)] else { return nil }
        if let exact = table[loc] { return exact }
        for d in 1...NotebookIndex.locTolerance {
            if let t = table[loc - d] { return t }
            if let t = table[loc + d] { return t }
        }
        return nil
    }

    /// 突合用の正規化。全角/半角・大文字小文字・記号・空白の差を吸収する
    /// （端末側は「タイトル (著者)」、Web側は著者なし。記号を落とすので前方一致で足りる）
    static func normalize(_ s: String) -> String {
        let folded = s.precomposedStringWithCompatibilityMapping.lowercased()
        let kept = folded.unicodeScalars.filter { u in
            (u.value >= 0x30 && u.value <= 0x39)      // 0-9
                || (u.value >= 0x61 && u.value <= 0x7A) // a-z
                || (u.value >= 0x3040 && u.value <= 0x30FF) // かな
                || (u.value >= 0x4E00 && u.value <= 0x9FFF) // 漢字
        }
        return String(String.UnicodeScalarView(kept))
    }

    public init() {}

    public init(json data: Data) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let books = root["books"] as? [[String: Any]] else { return }
        for b in books {
            guard let title = b["title"] as? String,
                  let items = b["items"] as? [[String: Any]] else { continue }
            var table: [Int: String] = [:]
            for i in items {
                guard let loc = i["loc"] as? Int,
                      let text = i["text"] as? String,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { continue }
                table[loc] = text
            }
            guard !table.isEmpty else { continue }
            let key = NotebookIndex.normalize(title)
            // 同名の版が複数あるときは項目が多い方を採る
            if let existing = byTitle[key], existing.count >= table.count { continue }
            byTitle[key] = table
        }
    }

    public init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        self.init(json: data)
        if byTitle.isEmpty { return nil }
    }

    /// 既定の置き場を順に探す。corpus のパイプライン出力を第一候補にする
    public static func defaultLocations() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Documents/corpus/kindle/notebook/kindle-notebook.json"),
            home.appendingPathComponent("Library/Application Support/KindleLife/kindle-notebook.json"),
            home.appendingPathComponent("Downloads/kindle-notebook.json"),
        ]
    }

    public static func loadDefault() -> NotebookIndex {
        for url in defaultLocations() {
            if let idx = NotebookIndex(contentsOf: url) { return idx }
        }
        return NotebookIndex()
    }
}
