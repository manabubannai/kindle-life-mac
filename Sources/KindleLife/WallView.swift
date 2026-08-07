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
        case tasks = "タスク"
    }
    @State private var filter: Filter = .all
    @State private var search = ""

    private var items: [Highlight] {
        var list = bookId == nil ? state.highlights : state.highlights.filter { $0.bookId == bookId }
        switch filter {
        case .all: break
        case .withNote:
            list = list.filter { $0.noteContent?.isEmpty == false }
        case .tasks:
            list = list.filter { $0.noteContent?.contains(state.taskKeyword) == true }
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
                Text("\(items.count)件・新しい順")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if items.isEmpty {
                emptyView
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270, maximum: 400), spacing: 12, alignment: .top)],
                              spacing: 12) {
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
