import SwiftUI
import KindleLifeCore

struct TasksView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            if state.tasks.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("タスクはまだありません")
                        .font(.title3)
                    Text("Kindleでハイライトにメモを付け、その中に「\(state.taskKeyword)」と書くと、\n同期した瞬間にAIが実行してここに結果が並びます。")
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await state.runPendingTasks() }
                } label: {
                    Label("待機中を実行", systemImage: "play.fill")
                }
                .disabled(state.isRunningTasks
                          || !state.tasks.contains { $0.status == .pending })
            }
        }
    }
}

struct TaskCard: View {
    @EnvironmentObject var state: AppState
    var task: TaskRow
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                statusBadge
                Text(task.bookTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if let d = task.executedAt {
                    Text(klDateTimeFormatter.string(from: d))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Button {
                    state.rerunTask(task.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("再実行")
                .disabled(task.status == .running)
                Button {
                    state.dismissTask(task.id)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("このタスクを片付ける（一覧から消す）")
                .disabled(task.status == .running)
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

            switch task.status {
            case .done:
                if let result = task.result {
                    Divider()
                    DisclosureGroup(isExpanded: $expanded) {
                        Text(LocalizedStringKey(result))
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } label: {
                        HStack {
                            Text("AIの回答")
                                .font(.callout.bold())
                            if let m = task.model {
                                Text(m).font(.caption).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(result, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .help("回答をコピー")
                        }
                    }
                }
            case .failed:
                if let err = task.error {
                    Text(err)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            case .running:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("実行中…").font(.callout).foregroundStyle(.secondary)
                }
            case .pending, .dismissed:
                Text("待機中")
                    .font(.callout)
                    .foregroundStyle(.secondary)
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

    private var statusBadge: some View {
        let (label, color): (String, Color) = {
            switch task.status {
            case .pending, .dismissed: return ("待機中", .gray)
            case .running: return ("実行中", .blue)
            case .done: return ("完了", .green)
            case .failed: return ("失敗", .red)
            }
        }()
        return Text(label)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
