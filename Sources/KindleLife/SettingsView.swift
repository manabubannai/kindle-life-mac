import SwiftUI
import KindleLifeCore

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var provider: AIProviderKind = .gemini
    @State private var apiKey = ""
    @State private var model = ""
    @State private var keyword = "タスク"
    @State private var loaded = false

    var body: some View {
        Form {
            Section("AI（タスク実行に使用）") {
                Picker("プロバイダ", selection: $provider) {
                    ForEach(AIProviderKind.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .onChange(of: provider) { _, newValue in
                    state.providerKind = newValue
                    apiKey = state.apiKey(for: newValue)
                    model = state.modelName
                }
                SecureField("APIキー", text: $apiKey, prompt: Text(provider == .gemini ? "AIza…" : "sk-ant-…"))
                    .onChange(of: apiKey) { _, newValue in
                        state.setAPIKey(newValue, for: provider)
                    }
                TextField("モデル（空欄で標準: \(provider.defaultModel)）", text: $model)
                    .onChange(of: model) { _, newValue in
                        state.modelName = newValue
                    }
                if provider == .gemini {
                    Link("APIキーの取り方（Google AI Studio・無料枠あり）",
                         destination: URL(string: "https://aistudio.google.com/apikey")!)
                        .font(.callout)
                } else {
                    Link("APIキーの取り方（Anthropic Console）",
                         destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                        .font(.callout)
                }
            }

            Section("タスク") {
                Toggle("同期したら自動でタスクを実行する", isOn: Binding(
                    get: { state.autoExecute },
                    set: { state.autoExecute = $0 }))
                TextField("タスクの合図（メモに含める言葉）", text: $keyword)
                    .onChange(of: keyword) { _, newValue in
                        state.taskKeyword = newValue
                    }
                Text("Kindleのメモにこの言葉が入っていると、AIへの指示として実行されます。")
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
                新しいKindle（Finderに表示されない機種）は、Web版どこでも取り込み対応まではファイルの手動取り込み（⌘I またはウィンドウへドロップ）か、吸い出しツールの出力先をこの監視フォルダに指定してください。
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
            provider = state.providerKind
            apiKey = state.apiKey(for: provider)
            model = state.modelName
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
