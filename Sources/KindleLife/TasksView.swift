import SwiftUI
import KindleLifeCore

/// 「タスク」と書いたメモの一覧（表示のみ。実行機能は持たない）
struct TasksView: View {
    @EnvironmentObject var state: AppState
    @State private var showDismissed = false

    var body: some View {
        Group {
            if state.tasks.isEmpty && state.dismissedTasks.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "checklist")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("タスクはまだありません")
                        .font(.title3)
                    Text("Kindleでハイライトにメモを付け、その中に「\(state.taskKeyword)」と書くと、\n同期したときにここへ一覧で並びます。")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(state.tasks) { task in
                            TaskCard(task: task)
                        }

                        if !state.dismissedTasks.isEmpty {
                            dismissedSection
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("タスク")
    }

    /// 一覧下部の「完了済み」折りたたみセクション
    private var dismissedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation { showDismissed.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showDismissed ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                    Text("完了済み（\(state.dismissedTasks.count)）")
                        .font(.headline)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showDismissed {
                ForEach(state.dismissedTasks) { task in
                    DismissedTaskRow(task: task)
                }

                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        state.deleteAllDismissed()
                    } label: {
                        Text("完了済みをすべて削除")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("完了済みタスクをすべて完全に削除する（再同期でも復活しません）")
                }
            }
        }
        .padding(.top, 8)
    }
}

struct TaskCard: View {
    @EnvironmentObject var state: AppState
    var task: TaskRow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(task.bookTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    state.dismissTask(task.id)
                } label: {
                    Label("完了", systemImage: "checkmark.circle")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("このタスクを完了にする（一覧の下の「完了済み」に移動）")
            }

            Text(task.noteContent)
                .font(.body.weight(.semibold))
                .textSelection(.enabled)

            if let h = task.highlightContent, !h.isEmpty {
                Text(h)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        Rectangle().frame(width: 2).foregroundStyle(.quaternary)
                    }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }
}

/// 完了済みセクション内の1行（打ち消し線＋戻す/削除）
struct DismissedTaskRow: View {
    @EnvironmentObject var state: AppState
    var task: TaskRow

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.noteContent)
                    .font(.callout)
                    .strikethrough()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text(task.bookTitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                state.restoreTask(task.id)
            } label: {
                Text("戻す")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("タスク一覧に戻す")

            Button(role: .destructive) {
                state.deleteTask(task.id)
            } label: {
                Text("削除")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("完全に削除する（再同期でも復活しません）")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }
}
