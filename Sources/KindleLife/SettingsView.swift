import SwiftUI
import KindleLifeCore

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var keyword = "タスク"
    @State private var loaded = false

    var body: some View {
        Form {
            Section("タスク") {
                TextField("タスクの合図（メモに含める言葉）", text: $keyword)
                    .onChange(of: keyword) { _, newValue in
                        state.taskKeyword = newValue
                    }
                Text("Kindleのメモにこの言葉が入っていると、「タスク」タブに一覧で表示されます。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("取り込み") {
                LabeledContent("監視フォルダ") {
                    HStack {
                        Text(state.watchFolder.isEmpty ? "未設定" : state.watchFolder)
                            .foregroundStyle(state.watchFolder.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("選択…") { pickFolder() }
                        if !state.watchFolder.isEmpty {
                            Button("解除") { state.watchFolder = "" }
                        }
                    }
                }
                Text("""
                このフォルダに My Clippings.txt（.txt）が置かれる/更新されると自動で取り込みます。
                旧世代のKindle（USB接続でFinderに表示される機種）は接続するだけで自動取り込みされます。
                新しいKindle（Finderに表示されない機種）は、ファイルの手動取り込み（⌘I またはウィンドウへドロップ）か、吸い出しツールの出力先をこの監視フォルダに指定してください。
                """)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("設定")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            keyword = state.taskKeyword
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "このフォルダを監視"
        if panel.runModal() == .OK, let url = panel.url {
            state.watchFolder = url.path
        }
    }
}
