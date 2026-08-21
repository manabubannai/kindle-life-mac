import Foundation
import CryptoKit

// 統合後のモデル（ストア投入用）
public struct BookRecord: Equatable {
    public var title: String
    public var author: String?
}

public struct HighlightRecord: Equatable {
    public var bookTitle: String
    public var page: String?
    public var locStart: Int?
    public var locEnd: Int?
    public var addedAt: Date
    public var content: String
    public var hash: String
    /// コピー上限で本文が取れず、ノートブックからも埋まらなかったハイライト。
    /// 位置と日付だけが残る（ウォールには個別表示せず、冊ごとにまとめて出す）
    public var isLimited: Bool = false
}

public struct NoteRecord: Equatable {
    public var bookTitle: String
    public var page: String?
    public var location: Int?
    public var addedAt: Date
    public var content: String
    /// 紐付くハイライトのhash（位置が一致/近傍のもの）。なければnil
    public var highlightHash: String?
    /// 位置キー（location優先、なければpage）。同一位置のメモは最新版だけを残すためのキー
    public var positionKey: String
}

public struct ConsolidatedClippings {
    public var books: [BookRecord]
    public var highlights: [HighlightRecord]
    public var notes: [NoteRecord]
}

/// 生エントリ列を「最終状態」へ統合する。
/// 実データで確認済みのKindleの挙動:
/// - メモは編集途中の版が数秒おきに別エントリとして追記される（"che" → "check if..." のように成長する）
///   → 同一書籍・同一位置のメモは「作成日時が最新のもの」だけが最終版
/// - ハイライトも範囲を広げ直すと旧エントリが残る
///   → 同一書籍で範囲が重なり、本文が包含関係にあるものは長い方（新しい方）だけ残す
public enum Consolidator {

    public static func consolidate(_ raw: [RawClipping]) -> ConsolidatedClippings {
        consolidate(raw, notebook: NotebookIndex())
    }

    /// notebook: Web版ノートブックから吸い出した本文。コピー上限で欠けた本文をここから埋める
    public static func consolidate(_ rawInput: [RawClipping], notebook: NotebookIndex) -> ConsolidatedClippings {
        // コピー上限に当たった本文を、取れる範囲でノートブックの原文に差し替えてから統合する。
        // 埋まったものは以降ふつうのハイライトとして扱えるので、包含判定や重複除去も効くようになる。
        let raw: [RawClipping] = notebook.isEmpty ? rawInput : rawInput.map { c in
            guard c.isLimited else { return c }
            guard let text = notebook.text(title: c.bookTitle, loc: c.locStart) else { return c }
            var filled = c
            filled.content = text
            filled.isLimited = false
            return filled
        }
        return consolidateResolved(raw)
    }

    private static func consolidateResolved(_ raw: [RawClipping]) -> ConsolidatedClippings {
        var books: [String: BookRecord] = [:]
        var order: [String] = []

        for c in raw {
            let title = c.bookTitle
            if books[title] == nil {
                books[title] = BookRecord(title: title, author: c.author)
                order.append(title)
            } else if books[title]?.author == nil, let a = c.author {
                books[title]?.author = a
            }
        }

        // --- メモ: (書籍, 位置キー)ごとに最新だけ残す ---
        var latestNotes: [String: RawClipping] = [:]
        for c in raw where c.kind == .note {
            let key = c.bookTitle + "\u{1}" + positionKey(of: c)
            if let existing = latestNotes[key] {
                if c.addedAt >= existing.addedAt { latestNotes[key] = c }
            } else {
                latestNotes[key] = c
            }
        }

        // --- ハイライト: 完全重複除去 → 包含関係の統合 ---
        var seenHashes = Set<String>()
        var seenLimited = Set<String>()
        var highlightsByBook: [String: [RawClipping]] = [:]
        for c in raw where c.kind == .highlight {
            let h = Self.hash(of: c)
            if seenHashes.contains(h) { continue }
            seenHashes.insert(h)
            if c.isLimited {
                // 本文が全部同じ定型文なので、包含判定では畳めない。
                // 同一書籍・同一位置のものだけ1件にまとめる
                let key = c.bookTitle + "\u{1}" + String(c.locStart ?? -1)
                if seenLimited.contains(key) { continue }
                seenLimited.insert(key)
            }
            highlightsByBook[c.bookTitle, default: []].append(c)
        }

        var finalHighlights: [HighlightRecord] = []
        for (title, list) in highlightsByBook {
            var kept: [RawClipping] = []
            for c in list {
                var superseded = false
                var removeIdx: [Int] = []
                for (i, k) in kept.enumerated() {
                    guard !c.isLimited, !k.isLimited else { continue }
                    guard rangesOverlap(c, k) else { continue }
                    // 範囲を取り直したときに本文が同じで位置だけ違う残骸ができる。先に採った方を残す
                    if k.content == c.content { superseded = true; break }
                    if k.content.contains(c.content), k.content != c.content {
                        superseded = true
                        break
                    }
                    if c.content.contains(k.content), c.content != k.content {
                        removeIdx.append(i)
                    }
                }
                if superseded { continue }
                for i in removeIdx.reversed() { kept.remove(at: i) }
                kept.append(c)
            }
            for c in kept {
                finalHighlights.append(HighlightRecord(
                    bookTitle: title,
                    page: c.page,
                    locStart: c.locStart,
                    locEnd: c.locEnd,
                    addedAt: c.addedAt,
                    content: c.content,
                    hash: Self.hash(of: c),
                    isLimited: c.isLimited
                ))
            }
        }

        // --- メモ→ハイライト紐付け ---
        var finalNotes: [NoteRecord] = []
        for c in latestNotes.values {
            let candidates = finalHighlights.filter { $0.bookTitle == c.bookTitle }
            let match = bestHighlight(for: c, in: candidates)
            finalNotes.append(NoteRecord(
                bookTitle: c.bookTitle,
                page: c.page,
                location: c.locStart,
                addedAt: c.addedAt,
                content: c.content,
                highlightHash: match?.hash,
                positionKey: positionKey(of: c)
            ))
        }

        let sortedHighlights = finalHighlights.sorted {
            ($0.bookTitle, $0.locStart ?? 0, $0.addedAt) < ($1.bookTitle, $1.locStart ?? 0, $1.addedAt)
        }
        let sortedNotes = finalNotes.sorted {
            ($0.bookTitle, $0.location ?? 0) < ($1.bookTitle, $1.location ?? 0)
        }
        return ConsolidatedClippings(
            books: order.compactMap { books[$0] },
            highlights: sortedHighlights,
            notes: sortedNotes
        )
    }

    static func positionKey(of c: RawClipping) -> String {
        if let l = c.locStart { return "loc:\(l)" }
        if let p = c.page { return "page:\(p)" }
        return "content:\(c.content.prefix(20))"
    }

    static func rangesOverlap(_ a: RawClipping, _ b: RawClipping) -> Bool {
        guard let as_ = a.locStart, let ae = a.locEnd, let bs = b.locStart, let be = b.locEnd else {
            // 位置情報がなければページ一致で近傍とみなす
            return a.page != nil && a.page == b.page
        }
        return as_ <= be && bs <= ae
    }

    /// メモの位置を含むハイライト → なければ位置が最も近いもの（±5以内）
    static func bestHighlight(for note: RawClipping, in candidates: [HighlightRecord]) -> HighlightRecord? {
        guard let loc = note.locStart else {
            // 位置がなければページ一致で最初のもの
            return candidates.first { $0.page != nil && $0.page == note.page }
        }
        if let containing = candidates.first(where: {
            if let s = $0.locStart, let e = $0.locEnd { return s <= loc && loc <= e }
            return false
        }) {
            return containing
        }
        let near = candidates.compactMap { h -> (Int, HighlightRecord)? in
            guard let s = h.locStart, let e = h.locEnd else { return nil }
            let d = min(abs(s - loc), abs(e - loc))
            return d <= 5 ? (d, h) : nil
        }
        return near.min { $0.0 < $1.0 }?.1
    }

    public static func hash(of c: RawClipping) -> String {
        let locS: String = c.locStart == nil ? "" : "\(c.locStart!)"
        let locE: String = c.locEnd == nil ? "" : "\(c.locEnd!)"
        let parts: [String] = [c.bookTitle, c.kind.rawValue, locS, locE, c.page ?? "", c.content]
        let base = parts.joined(separator: "\u{1}")
        let digest = SHA256.hash(data: Data(base.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
