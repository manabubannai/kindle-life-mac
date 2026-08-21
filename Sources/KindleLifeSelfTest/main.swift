// パーサ・統合・ストアの自己検証。
//   swift run KindleLifeSelfTest                      # 合成フィクスチャで検証
//   REAL_CLIPPINGS=<path> swift run KindleLifeSelfTest # 実ファイルでも煙テスト
// 失敗があれば非0で終了する。
import Foundation
import KindleLifeCore

var failures = 0

func check(_ cond: Bool, _ label: String) {
    if cond {
        print("  ok: \(label)")
    } else {
        failures += 1
        print("  FAIL: \(label)")
    }
}

func check<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual == expected {
        print("  ok: \(label)")
    } else {
        failures += 1
        print("  FAIL: \(label) — got \(actual), want \(expected)")
    }
}

// 実ファイルと同じ形式の合成フィクスチャ（BOM付きタイトル・CRLF・英語メタ行・メモの編集途中版）
let fixture = [
    "\u{FEFF}サンプルの本 (山田 太郎)\r",
    "- Your Highlight on page 7 | Location 43-45 | Added on Friday, April 10, 2026 5:34:21 PM\r",
    "\r",
    "これはハイライトされた本文です。\r",
    "==========\r",
    "\u{FEFF}サンプルの本 (山田 太郎)\r",
    "- Your Note on page 7 | Location 43 | Added on Friday, April 10, 2026 5:34:24 PM\r",
    "\r",
    "この件を調べる、タ\r",
    "==========\r",
    "\u{FEFF}サンプルの本 (山田 太郎)\r",
    "- Your Note on page 7 | Location 43 | Added on Friday, April 10, 2026 5:34:30 PM\r",
    "\r",
    "この件を調べる、タスク-> アイデア帳\r",
    "==========\r",
    "\u{FEFF}Gmail - メルマガ「Future Report」Vol.773 (Unknown)\r",
    "- Your Highlight on Location 100-102 | Added on Saturday, April 11, 2026 9:00:00 AM\r",
    "\r",
    "メルマガのハイライト。\r",
    "==========\r",
    "\u{FEFF}日本語FWの本 (著者 名)\r",
    "- ハイライト | 位置No. 200-210 | 作成日: 2026年4月12日日曜日 17:34:21\r",
    "\r",
    "日本語ファームウェアの形式。\r",
    "==========\r",
    "\u{FEFF}サンプルの本 (山田 太郎)\r",
    "- Your Bookmark on page 9 | Location 60 | Added on Friday, April 10, 2026 6:00:00 PM\r",
    "\r",
    "==========\r"
].joined(separator: "\n")

print("[1] パーサ基本")
let raw = ClippingsParser.parse(fixture)
check(raw.count, 6, "エントリ数（highlight3 + note2 + bookmark1）")
let first = raw[0]
check(first.bookTitle, "サンプルの本", "タイトル（BOM除去）")
check(first.author, "山田 太郎", "著者")
check(first.kind, .highlight, "種別")
check(first.page, "7", "ページ")
check(first.locStart, 43, "位置start")
check(first.locEnd, 45, "位置end")
check(first.content, "これはハイライトされた本文です。", "本文")
let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: first.addedAt)
check(comps.year, 2026, "年")
check(comps.month, 4, "月")
check(comps.day, 10, "日")
check(comps.hour, 17, "時（PM変換）")

print("[2] 日本語ファームウェア")
let ja = raw.first { $0.bookTitle == "日本語FWの本" }
check(ja != nil, "日本語メタ行を解釈")
check(ja?.locStart, 200, "位置No.")
check(Calendar(identifier: .gregorian).component(.hour, from: ja?.addedAt ?? .distantPast), 17, "作成日の時刻")

print("[3] Unknown著者はnil")
let gmail = raw.first { $0.bookTitle.hasPrefix("Gmail") }
check(gmail != nil && gmail?.author == nil, "author=nil")
check(gmail?.locStart, 100, "Locationのみのメタ行")

print("[4] 統合（メモのドラフト潰し・紐付け）")
let c = Consolidator.consolidate(raw)
let notes = c.notes.filter { $0.bookTitle == "サンプルの本" }
check(notes.count, 1, "同一位置のメモは最新1件だけ")
check(notes.first?.content, "この件を調べる、タスク-> アイデア帳", "最終版の本文")
let h = c.highlights.first { $0.bookTitle == "サンプルの本" }
check(notes.first?.highlightHash, h?.hash, "位置43を含むハイライトに紐付く")
check(c.highlights.count, 3, "ブックマークは含まれない")

print("[5] ハイライトの包含統合")
let supText = [
    "\u{FEFF}本A (X)\r",
    "- Your Highlight on Location 10-11 | Added on Friday, April 10, 2026 1:00:00 PM\r",
    "\r",
    "短いハイライト\r",
    "==========\r",
    "\u{FEFF}本A (X)\r",
    "- Your Highlight on Location 10-14 | Added on Friday, April 10, 2026 1:01:00 PM\r",
    "\r",
    "短いハイライトを広げた長い版\r",
    "==========\r"
].joined(separator: "\n")
let sup = Consolidator.consolidate(ClippingsParser.parse(supText))
check(sup.highlights.count, 1, "範囲重複+包含は1件に統合")
check(sup.highlights.first?.content, "短いハイライトを広げた長い版", "長い方が残る")

print("[6] ストア（差分投入・タスク検出）")
let tmp = FileManager.default.temporaryDirectory
    .appendingPathComponent("kltest-\(UUID().uuidString).db").path
defer { try? FileManager.default.removeItem(atPath: tmp) }
do {
    let store = try Store(path: tmp)
    let stats = try store.ingest(c, taskKeyword: "タスク")
    check(stats.newHighlights, 3, "新規ハイライト数")
    check(stats.newTasks, 1, "タスク検出数")
    let stats2 = try store.ingest(c, taskKeyword: "タスク")
    check(stats2.newHighlights, 0, "再取り込みで差分ゼロ（ハイライト）")
    check(stats2.newTasks, 0, "再取り込みで差分ゼロ（タスク）")
    let tasks = try store.tasks()
    check(tasks.count, 1, "タスク行")
    check(tasks.first?.status, .pending, "初期状態pending")
    check(tasks.first?.highlightContent, "これはハイライトされた本文です。", "タスクにハイライト本文が付く")
    check(try store.books().count, 3, "書籍数")

    print("[7] 完了・削除が再同期で復活しない")
    let taskId = tasks[0].id

    // dismiss → メモ内容を変えて再ingest → 復活しない（本文は追従する）
    try store.dismissTask(taskId)
    check(try store.tasks().count, 0, "完了すると一覧から消える")
    check(try store.dismissedTasks().count, 1, "完了済みに入る")
    let edited = fixture.replacingOccurrences(
        of: "この件を調べる、タスク-> アイデア帳",
        with: "この件を調べる、タスク-> アイデア帳（追記あり）")
    let cEdited = Consolidator.consolidate(ClippingsParser.parse(edited))
    let statsE = try store.ingest(cEdited, taskKeyword: "タスク")
    check(statsE.newTasks, 0, "完了済みは再ingestでpendingに戻らない")
    check(try store.tasks().count, 0, "完了済みは一覧に復活しない")
    check(try store.dismissedTasks().count, 1, "完了済みのまま")
    check(try store.dismissedTasks().first?.noteContent,
          "この件を調べる、タスク-> アイデア帳（追記あり）", "完了済みでも本文は追従する")

    // 戻す → pending に戻る
    try store.restoreTask(taskId)
    check(try store.tasks().first?.status, .pending, "戻すとpendingに戻る")

    // delete → 再ingest → 復活しない（一覧にも完了済みにも出ない）
    try store.dismissTask(taskId)
    try store.deleteTask(taskId)
    check(try store.tasks().count, 0, "削除すると一覧に出ない")
    check(try store.dismissedTasks().count, 0, "削除すると完了済みにも出ない")
    let statsD = try store.ingest(cEdited, taskKeyword: "タスク")
    check(statsD.newTasks, 0, "削除済みは再ingestで再検出されない")
    check(try store.tasks().count, 0, "削除済みは復活しない")
    let edited2 = edited.replacingOccurrences(of: "（追記あり）", with: "（さらに追記）")
    _ = try store.ingest(Consolidator.consolidate(ClippingsParser.parse(edited2)), taskKeyword: "タスク")
    check(try store.tasks().count, 0, "削除後にメモを再編集しても復活しない")

    // deleteAllDismissed → 完了済みが全削除され、再ingestでも復活しない
    try store.restoreTask(taskId)
    try store.dismissTask(taskId)
    let deletedCount = try store.deleteAllDismissed()
    check(deletedCount, 1, "完了済みをすべて削除の件数")
    check(try store.dismissedTasks().count, 0, "全削除で完了済みが空になる")
    _ = try store.ingest(cEdited, taskKeyword: "タスク")
    check(try store.tasks().count, 0, "全削除後も再ingestで復活しない")
} catch {
    failures += 1
    print("  FAIL: ストア検証で例外 \(error)")
}

if let path = ProcessInfo.processInfo.environment["REAL_CLIPPINGS"] {
    print("[8] 実ファイル煙テスト: \(path)")
    do {
        let text = try String(contentsOfFile: path, encoding: .utf8)
        let rawR = ClippingsParser.parse(text)
        check(rawR.count > 100, "生エントリ100件超（\(rawR.count)件）")
        let cR = Consolidator.consolidate(rawR)
        var keys = Set<String>()
        var dup = 0
        for n in cR.notes {
            let k = n.bookTitle + "|" + n.positionKey
            if keys.contains(k) { dup += 1 }
            keys.insert(k)
        }
        check(dup, 0, "メモの位置キー重複なし")
        let taskNotes = cR.notes.filter { $0.content.contains("タスク") }
        print("  → books=\(cR.books.count) highlights=\(cR.highlights.count) notes=\(cR.notes.count) タスク候補=\(taskNotes.count)")
        for t in taskNotes.prefix(10) {
            print("    ・[\(t.bookTitle.prefix(30))] \(t.content.prefix(80))")
        }
        // 実データをDBに通す
        let tmp2 = FileManager.default.temporaryDirectory
            .appendingPathComponent("klreal-\(UUID().uuidString).db").path
        defer { try? FileManager.default.removeItem(atPath: tmp2) }
        let store = try Store(path: tmp2)
        let stats = try store.ingest(cR, taskKeyword: "タスク")
        print("  → ingest: highlights=\(stats.newHighlights) notes=\(stats.newOrUpdatedNotes) tasks=\(stats.newTasks)")
        let stats2 = try store.ingest(cR, taskKeyword: "タスク")
        check(stats2.newHighlights == 0 && stats2.newTasks == 0, "実データ再取り込みで差分ゼロ")

        // コピー上限ぶんが、実際のノートブック取得結果でどれだけ埋まるか
        let nb = NotebookIndex.loadDefault()
        let limitedRaw = rawR.filter { $0.isLimited }.count
        if nb.isEmpty {
            print("  → ノートブックJSONが見つからないので穴埋めなし（上限ぶん \(limitedRaw)件）")
        } else {
            let cFilled = Consolidator.consolidate(rawR, notebook: nb)
            let still = cFilled.highlights.filter { $0.isLimited }.count
            print("  → ノートブック \(nb.bookCount)冊/\(nb.itemCount)件 で穴埋め: "
                  + "上限ぶん \(limitedRaw)件 → 残り \(still)件")
            check(still < limitedRaw, "ノートブックで実データの穴が減る")
        }
    } catch {
        failures += 1
        print("  FAIL: 実ファイル検証で例外 \(error)")
    }
}


// MARK: - [8] コピー上限（本文が定型文に差し替わる）
print("[8] コピー上限のハイライト")
do {
    let limitedFixture = [
        "\u{FEFF}上限に当たる本 (著者名)\r",
        "- Your Highlight on page 3 | Location 100-102 | Added on Friday, April 10, 2026 5:00:00 PM\r",
        "\r",
        "<You have reached the clipping limit for this item>\r",
        "==========\r",
        "\u{FEFF}上限に当たる本 (著者名)\r",
        "- Your Highlight on page 4 | Location 200-203 | Added on Friday, April 10, 2026 5:01:00 PM\r",
        "\r",
        "<You have reached the clipping limit for this item>\r",
        "==========\r",
        // 同じ位置の重複エントリ（端末が二重に書くことがある）
        "\u{FEFF}上限に当たる本 (著者名)\r",
        "- Your Highlight on page 4 | Location 200-204 | Added on Friday, April 10, 2026 5:01:30 PM\r",
        "\r",
        "<You have reached the clipping limit for this item>\r",
        "==========\r",
        "\u{FEFF}上限に当たる本 (著者名)\r",
        "- Your Highlight on page 5 | Location 300-301 | Added on Friday, April 10, 2026 5:02:00 PM\r",
        "\r",
        "ふつうに取れた本文。\r",
        "==========\r",
    ].joined(separator: "\n")

    let raw = ClippingsParser.parse(limitedFixture)
    check(raw.filter { $0.isLimited }.count, 3, "定型文を上限として検出する")
    check(raw.filter { !$0.isLimited }.count, 1, "ふつうの本文は上限扱いしない")

    // ノートブック無し: 同一位置は1件に畳まれ、別位置は残る
    let c0 = Consolidator.consolidate(raw)
    check(c0.highlights.filter { $0.isLimited }.count, 2, "同一位置の上限エントリは1件に畳む")
    check(c0.highlights.filter { !$0.isLimited }.count, 1, "本文ありは残る")

    // ノートブックがあれば本文が埋まる（位置No. は±3までずれても引ける）
    let notebookJSON = """
    {"source":"test","books":[{"asin":"X","title":"上限に当たる本","author":"著者名",
      "items":[{"loc":100,"page":3,"text":"ノートブックから復元した本文A","note":""},
               {"loc":202,"page":4,"text":"ノートブックから復元した本文B","note":""}]}]}
    """
    let idx = NotebookIndex(json: Data(notebookJSON.utf8))
    check(idx.isEmpty, false, "ノートブックJSONを読める")
    let c1 = Consolidator.consolidate(raw, notebook: idx)
    check(c1.highlights.filter { $0.isLimited }.count, 0, "ノートブックで全部埋まる")
    check(c1.highlights.contains { $0.content == "ノートブックから復元した本文A" }, true, "位置100が埋まる")
    check(c1.highlights.contains { $0.content == "ノートブックから復元した本文B" }, true, "位置200が±3のずれで埋まる")

    // 先に上限のまま入れたDBに、あとから埋まったぶんを入れても重複しない
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("kllimit-\(UUID().uuidString).db").path
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    let store = try Store(path: tmp)
    _ = try store.ingest(c0, taskKeyword: "タスク")
    check(try store.highlights().filter { $0.isLimited }.count, 2, "上限ぶんに印が付いてDBに入る")
    _ = try store.ingest(c1, taskKeyword: "タスク")
    let after = try store.highlights()
    check(after.filter { $0.isLimited }.count, 0, "本文が埋まったら印つきの行は消える")
    check(after.count, 3, "重複が残らない")
    check(try store.books().first?.limitedCount, 0, "書籍の未取得件数が0になる")
} catch {
    failures += 1
    print("  FAIL: コピー上限の検証で例外 \(error)")
}

if failures > 0 {
    print("\nNG: \(failures)件失敗")
    exit(1)
} else {
    print("\nすべてOK")
}
