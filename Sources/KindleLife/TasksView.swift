import SwiftUI
import KindleLifeCore

/// 「タスク」と書いたメモの一覧（表示のみ。実行機能は持たない）
struct TasksView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            if state.tasks.isEmpty {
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
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("タスク")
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
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.borderless)
                .help("このタスクを片付ける（一覧から消す）")
            }

            Text(task.noteContent)
                .font(.body.weight(.semibold))
                .textSelection(.enabled)

            if let h = task.highlightContent, !h.isEmpty {
                Text(h)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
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
