import Foundation

// My Clippings.txt の1エントリ（生データ）
public struct RawClipping: Equatable {
    public enum Kind: String {
        case highlight
        case note
        case bookmark
    }
    public var bookTitle: String
    public var author: String?
    public var kind: Kind
    public var page: String?
    public var locStart: Int?
    public var locEnd: Int?
    public var addedAt: Date
    public var content: String
    /// 出版社のコピー上限に当たり、本文がAmazonの定型文に差し替わっているか
    public var isLimited: Bool = false
}

/// My Clippings.txt がコピー上限に当たったときに本文の代わりに書かれる定型文。
/// 端末が本文を一切書かないので、このファイルからは原文を復元できない
/// （Web版ノートブック側から埋める。NotebookIndex を参照）
public enum ClippingLimit {
    static let markers = [
        "You have reached the clipping limit for this item",
        "この本ではクリップの上限に達しました",
    ]
    public static func isPlaceholder(_ content: String) -> Bool {
        let t = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count < 200 else { return false }   // 定型文だけの短い本文が対象
        return markers.contains { t.contains($0) }
    }
}

/// My Clippings.txt パーサ。
/// 実データで確認済みの仕様:
/// - 各エントリの先頭タイトル行にBOM(U+FEFF)が付く。改行はCRLF
/// - 区切りは "==========" の行
/// - メタ行は英語FW「- Your Highlight on page 7 | Location 43-43 | Added on Friday, April 10, 2026 5:34:21 PM」
///   日本語FW「- ハイライト | 位置No. 43-43 | 作成日: 2026年4月10日金曜日 17:34:21」の両方がありうる
/// - 解釈できないエントリはスキップして続行（ファイル全体を殺さない）
public enum ClippingsParser {

    public static func parse(_ text: String) -> [RawClipping] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var results: [RawClipping] = []
        for block in normalized.components(separatedBy: "==========") {
            if let c = parseBlock(block) {
                results.append(c)
            }
        }
        return results
    }

    private static func parseBlock(_ block: String) -> RawClipping? {
        var lines = block.components(separatedBy: "\n")
        // 前後の空行を除去
        while let f = lines.first, f.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard lines.count >= 2 else { return nil }

        let titleLine = stripBOM(lines[0]).trimmingCharacters(in: .whitespaces)
        let metaLine = lines[1].trimmingCharacters(in: .whitespaces)
        guard metaLine.hasPrefix("-") else { return nil }

        let (title, author) = splitTitleAuthor(titleLine)
        guard !title.isEmpty else { return nil }
        guard let meta = parseMeta(metaLine) else { return nil }

        let content = lines.dropFirst(2)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // ブックマークは本文なしが正常。それ以外は本文必須
        if meta.kind != .bookmark && content.isEmpty { return nil }

        return RawClipping(
            bookTitle: title,
            author: author,
            kind: meta.kind,
            page: meta.page,
            locStart: meta.locStart,
            locEnd: meta.locEnd,
            addedAt: meta.addedAt,
            content: content,
            isLimited: meta.kind == .highlight && ClippingLimit.isPlaceholder(content)
        )
    }

    static func stripBOM(_ s: String) -> String {
        var t = s
        while t.hasPrefix("\u{FEFF}") { t.removeFirst() }
        return t
    }

    /// 「タイトル (著者)」→ 末尾の括弧を著者として分離。括弧がなければ著者nil
    static func splitTitleAuthor(_ line: String) -> (String, String?) {
        guard line.hasSuffix(")") else { return (line, nil) }
        // 末尾の対応する開き括弧を探す（タイトル中の括弧に耐える）
        var depth = 0
        var idx = line.endIndex
        var openIdx: String.Index? = nil
        while idx > line.startIndex {
            idx = line.index(before: idx)
            let ch = line[idx]
            if ch == ")" || ch == "）" { depth += 1 }
            if ch == "(" || ch == "（" {
                depth -= 1
                if depth == 0 { openIdx = idx; break }
            }
        }
        guard let open = openIdx else { return (line, nil) }
        let title = String(line[..<open]).trimmingCharacters(in: .whitespaces)
        var author: String? = String(line[line.index(after: open)..<line.index(before: line.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        if author?.isEmpty == true || author == "Unknown" { author = nil }
        if title.isEmpty { return (line, nil) }  // 行全体が括弧のケース
        return (title, author)
    }

    struct Meta {
        var kind: RawClipping.Kind
        var page: String?
        var locStart: Int?
        var locEnd: Int?
        var addedAt: Date
    }

    static func parseMeta(_ line: String) -> Meta? {
        let lower = line.lowercased()
        let kind: RawClipping.Kind
        if lower.contains("highlight") || line.contains("ハイライト") {
            kind = .highlight
        } else if lower.contains("note") || line.contains("メモ") {
            kind = .note
        } else if lower.contains("bookmark") || line.contains("ブックマーク") {
            kind = .bookmark
        } else {
            return nil
        }

        var page: String? = nil
        var locStart: Int? = nil
        var locEnd: Int? = nil

        if let m = firstMatch(in: line, pattern: #"(?:page|ページ)\s*([0-9ivxlcIVXLC]+)"#) {
            page = m[1]
        }
        if let m = firstMatch(in: line, pattern: #"(?:[Ll]ocation|位置No\.?)\s*([0-9,]+)(?:\s*-\s*([0-9,]+))?"#) {
            locStart = Int(m[1].replacingOccurrences(of: ",", with: ""))
            if m.count > 2, !m[2].isEmpty {
                locEnd = Int(m[2].replacingOccurrences(of: ",", with: ""))
            }
        }
        if locEnd == nil { locEnd = locStart }

        var addedAt = Date.distantPast
        if let m = firstMatch(in: line, pattern: #"Added on\s+(.+)$"#) {
            addedAt = parseEnglishDate(m[1]) ?? .distantPast
        } else if let m = firstMatch(in: line, pattern: #"作成日:\s*(.+)$"#) {
            addedAt = parseJapaneseDate(m[1]) ?? .distantPast
        }

        return Meta(kind: kind, page: page, locStart: locStart, locEnd: locEnd, addedAt: addedAt)
    }

    // 正規表現ヘルパ: マッチ全体+キャプチャ群を返す（キャプチャ不成立は空文字）
    private static func firstMatch(in s: String, pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(s.startIndex..., in: s)
        guard let m = re.firstMatch(in: s, range: range) else { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            if let r = Range(m.range(at: i), in: s) {
                out.append(String(s[r]))
            } else {
                out.append("")
            }
        }
        return out
    }

    private static let enFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "EEEE, MMMM d, yyyy h:mm:ss a"
        return f
    }()

    private static let enFormatter24: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "EEEE, MMMM d, yyyy HH:mm:ss"
        return f
    }()

    private static let jaFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.timeZone = .current
        f.dateFormat = "yyyy年M月d日EEEE H:mm:ss"
        return f
    }()

    static func parseEnglishDate(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return enFormatter.date(from: t) ?? enFormatter24.date(from: t)
    }

    static func parseJapaneseDate(_ s: String) -> Date? {
        jaFormatter.date(from: s.trimmingCharacters(in: .whitespaces))
    }
}
