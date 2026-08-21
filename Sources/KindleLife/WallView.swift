import SwiftUI
import KindleLifeCore

/// 付箋ウォール: ハイライトを新しい順にカードで並べる（ネタ帳ボードのUI思想を踏襲）。
/// メモ（コメント）が主役・ハイライト本文は引用として下に添える。
struct WallView: View {
    @EnvironmentObject var state: AppState
    var bookId: Int64?

    enum Filter: String, CaseIterable {
        case all = "すべて"
        case withNote = "メモ付き"
    }
    @State private var filter: Filter = .all
    @State private var search = ""

    /// 表示範囲（本の絞り込みだけ効かせた素の一覧）
    private var scoped: [Highlight] {
        bookId == nil ? state.highlights : state.highlights.filter { $0.bookId == bookId }
    }

    /// コピー上限で本文が取れなかったぶん。個別には出さず、冊ごとにまとめて1枚出す
    private var limited: [Highlight] {
        scoped.filter { $0.isLimited }
    }

    private var items: [Highlight] {
        var list = scoped.filter { !$0.isLimited }
        switch filter {
        case .all: break
        case .withNote:
            list = list.filter { $0.noteContent?.isEmpty == false }
        }
        if !search.isEmpty {
            list = list.filter {
                $0.content.localizedCaseInsensitiveContains(search)
                    || ($0.noteContent?.localizedCaseInsensitiveContains(search) ?? false)
                    || $0.bookTitle.localizedCaseInsensitiveContains(search)
            }
        }
        return list
    }

    private var title: String {
        if let bid = bookId, let book = state.books.first(where: { $0.id == bid }) {
            return book.title
        }
        return "ハイライト"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)
                Spacer()
                Text(showLimitedCard
                     ? "\(items.count)件・新しい順（本文なし\(limited.count)件）"
                     : "\(items.count)件・新しい順")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if items.isEmpty && !showLimitedCard {
                emptyView
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270, maximum: 400), spacing: 12, alignment: .top)],
                              spacing: 12) {
                        if showLimitedCard {
                            LimitedCard(items: limited, showBook: bookId == nil)
                        }
                        ForEach(items) { h in
                            HighlightCard(highlight: h, showBook: bookId == nil, taskKeyword: state.taskKeyword)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle(title)
        .searchable(text: $search, prompt: "ハイライト・メモ・書名を検索")
    }

    /// 検索・絞り込み中は邪魔なので出さない
    private var showLimitedCard: Bool {
        !limited.isEmpty && filter == .all && search.isEmpty
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "book")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            if state.highlights.isEmpty {
                Text("まだハイライトがありません")
                    .font(.title3)
                Text("KindleをUSB接続するか、⌘I で My Clippings.txt を取り込んでください。\n（このウィンドウにファイルをドロップしてもOK）")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            } else {
                Text("条件に合うハイライトがありません")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// 日付表示はシステムの暦設定（仏暦等）に影響されないよう、西暦で固定する
let klDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "ja_JP")
    f.dateFormat = "yyyy/M/d"
    return f
}()

let klDateTimeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "ja_JP")
    f.dateFormat = "M/d HH:mm"
    return f
}()

struct HighlightCard: View {
    var highlight: Highlight
    var showBook: Bool
    var taskKeyword: String
    @State private var expanded = false

    private var isTask: Bool {
        highlight.noteContent?.contains(taskKeyword) == true
    }

    private var hasNote: Bool {
        highlight.noteContent?.isEmpty == false
    }

    private var collapseLimit: Int { hasNote ? 160 : 280 }

    private var mayTruncate: Bool {
        highlight.content.count > collapseLimit + 40
    }

    private var collapsedContent: String {
        guard mayTruncate else { return highlight.content }
        return String(highlight.content.prefix(collapseLimit)) + " …"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(klDateFormatter.string(from: highlight.addedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if isTask {
                    Label("タスク", systemImage: "sparkles")
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.15), in: Capsule())
                        .foregroundStyle(.purple)
                } else if hasNote {
                    Text("メモ")
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(.orange)
                }
                if let l = highlight.locStart {
                    Text("位置 \(l)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            if let note = highlight.noteContent, !note.isEmpty {
                Text(note)
                    .font(.body.weight(.semibold))
                    .textSelection(.enabled)
            }

            // lineLimit + textSelection の併用はmacOSで高さ計算が壊れて文字が重なるため、
            // 折りたたみは文字列の切り出しで行う（高さが決定的になる）
            Text(expanded ? highlight.content : collapsedContent)
                .font(hasNote ? .callout : .body)
                .foregroundStyle(hasNote ? .secondary : .primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if mayTruncate {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    Label(expanded ? "たたむ" : "続きを読む",
                          systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }

            if showBook {
                Text(highlight.bookTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.06))
        )
        .contextMenu {
            Button("ハイライトをコピー") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(highlight.content, forType: .string)
            }
            if let note = highlight.noteContent {
                Button("メモをコピー") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(note, forType: .string)
                }
            }
        }
    }

    private var cardColor: Color {
        if isTask { return Color.purple.opacity(0.06) }
        if hasNote { return Color.yellow.opacity(0.10) }
        return Color(nsColor: .controlBackgroundColor)
    }
}


/// コピー上限で本文が取れなかったハイライトのまとめ札。
/// Amazonが My Clippings.txt に本文を書かないので原文は復元できない。
/// 位置は残っているので、端末で開けば読める。
struct LimitedCard: View {
    var items: [Highlight]
    var showBook: Bool
    @State private var expanded = false

    private var byBook: [(String, [Highlight])] {
        Dictionary(grouping: items, by: { $0.bookTitle })
            .map { ($0.key, $0.value.sorted { ($0.locStart ?? 0) < ($1.locStart ?? 0) }) }
            .sorted { $0.1.count > $1.1.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("本文なし", systemImage: "lock.doc")
                    .font(.caption.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.gray.opacity(0.18), in: Capsule())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(items.count)件")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Text("Amazonのコピー上限に当たり、本文が取得できなかったハイライトです。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(byBook, id: \.0) { title, list in
                        VStack(alignment: .leading, spacing: 2) {
                            if showBook {
                                Text("\(title)（\(list.count)件）")
                                    .font(.caption.bold())
                                    .lineLimit(2)
                            }
                            Text(locationLine(list))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text("位置No. を端末のKindleで開けば本文は読めます。Web版ノートブックを取り込むと自動で埋まります。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                Label(expanded ? "たたむ" : "位置を見る",
                      systemImage: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }

    private func locationLine(_ list: [Highlight]) -> String {
        let locs = list.compactMap { $0.locStart }.map(String.init)
        let head = locs.prefix(40).joined(separator: ", ")
        return locs.count > 40 ? "位置 \(head) ほか\(locs.count - 40)件" : "位置 \(head)"
    }
}
