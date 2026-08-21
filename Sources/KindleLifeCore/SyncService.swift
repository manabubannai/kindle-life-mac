import Foundation

/// My Clippings.txt の取り込み口。
/// 経路: ①/Volumes（旧世代のUSBマスストレージ機） ②手動インポート ③監視フォルダ
/// ※現行Paperwhite等のMTP機はmacOSにマウントされないため①では取れない。
///   既存の吸い出しパイプライン（launchd + libmtp）がある場合は、その出力先を③に指定すれば自動連携できる。
public final class SyncService {
    private let store: Store

    public init(store: Store) {
        self.store = store
    }

    /// /Volumes 直下を走査して Kindle（マスストレージ機）を探す
    public static func findMountedClippings() -> URL? {
        let fm = FileManager.default
        guard let volumes = try? fm.contentsOfDirectory(atPath: "/Volumes") else { return nil }
        for v in volumes {
            let p = "/Volumes/\(v)/documents/My Clippings.txt"
            if fm.fileExists(atPath: p) {
                return URL(fileURLWithPath: p)
            }
        }
        return nil
    }

    /// 監視フォルダ内で最新の clippings ファイル（.txt）を返す
    public static func latestClippingsFile(in dir: URL) -> URL? {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return nil
        }
        return files
            .filter { $0.pathExtension.lowercased() == "txt" }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da < db
            }
    }

    public enum SyncError: Error, LocalizedError {
        case unreadable(String)
        case noEntries
        public var errorDescription: String? {
            switch self {
            case .unreadable(let p): return "ファイルを読めませんでした: \(p)"
            case .noEntries: return "ハイライトが見つかりませんでした（My Clippings.txt か確認してください）"
            }
        }
    }

    /// ファイルを取り込み、DBへ差分投入する
    @discardableResult
    public func importFile(_ url: URL, taskKeyword: String) throws -> SyncStats {
        guard let data = try? Data(contentsOf: url) else {
            throw SyncError.unreadable(url.path)
        }
        // UTF-8前提（Kindleの実出力）。だめならUTF-16も試す
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
        else {
            throw SyncError.unreadable(url.path)
        }
        return try importText(text, taskKeyword: taskKeyword)
    }

    @discardableResult
    public func importText(_ text: String, taskKeyword: String) throws -> SyncStats {
        let raw = ClippingsParser.parse(text)
        guard !raw.isEmpty else { throw SyncError.noEntries }
        // コピー上限で本文が欠けたぶんは、Web版ノートブックの取得結果があればそこから埋める
        let notebook = NotebookIndex.loadDefault()
        let limitedBefore = raw.filter { $0.isLimited }.count
        let consolidated = Consolidator.consolidate(raw, notebook: notebook)
        var stats = try store.ingest(consolidated, taskKeyword: taskKeyword)
        stats.stillLimited = consolidated.highlights.filter { $0.isLimited }.count
        stats.filledFromNotebook = max(0, limitedBefore - stats.stillLimited)
        return stats
    }
}
