import SwiftUI
import KindleLifeCore

/// 初回起動時の3ステップ・オンボーディング。
/// 目標: 説明なしで「キーを貼る→Kindleを挿すだけ」まで案内しきる
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @Binding var isPresented: Bool
    @State private var step = 0
    @State private var provider: AIProviderKind = .gemini
    @State private var apiKey = ""

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            Divider()
            HStack {
                if step > 0 {
                    Button("戻る") { step -= 1 }
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(i == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                Button(step == 2 ? "はじめる" : "次へ") {
                    if step == 1, !apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
                        state.providerKind = provider
                        state.setAPIKey(apiKey, for: provider)
                    }
                    if step == 2 {
                        isPresented = false
                    } else {
                        step += 1
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 460)
        .onAppear { provider = state.providerKind }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case 0:
            VStack(spacing: 16) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                Text("Kindle Life へようこそ")
                    .font(.largeTitle.bold())
                Text("""
                Kindleのハイライトがこのアプリに自動で集まります。
                さらに、読書中にハイライトへ付けたメモに「タスク」と書くと、
                AIがそれを実行して結果を届けます。
                """)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            }
        case 1:
            VStack(alignment: .leading, spacing: 16) {
                Text("① AIとつなぐ")
                    .font(.title.bold())
                Text("タスクの実行に、あなた自身のAI APIキーを使います（キーはこのMacのKeychainにだけ保存されます）。あとで設定タブからでも変更できます。")
                    .foregroundStyle(.secondary)
                Picker("AI", selection: $provider) {
                    ForEach(AIProviderKind.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                SecureField("APIキー", text: $apiKey,
                            prompt: Text(provider == .gemini ? "AIza…" : "sk-ant-…"))
                    .textFieldStyle(.roundedBorder)
                if provider == .gemini {
                    Link("→ キーを無料で取得（Google AI Studio・2分）",
                         destination: URL(string: "https://aistudio.google.com/apikey")!)
                } else {
                    Link("→ キーを取得（Anthropic Console）",
                         destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                }
                Text("あとで設定する場合は空欄のまま「次へ」")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
        default:
            VStack(alignment: .leading, spacing: 16) {
                Text("② あとはKindleを挿すだけ")
                    .font(.title.bold())
                Label {
                    Text("KindleをUSBケーブルでこのMacにつなぐと、ハイライトが自動で取り込まれます（Finderに表示されない機種でもOK）")
                } icon: {
                    Image(systemName: "cable.connector")
                }
                Label {
                    Text("読書中、ハイライトにメモを付けて「タスク」と書いておくと、次につないだ瞬間にAIが実行します。\n例: 「この理論の反対意見を調べる タスク」")
                } icon: {
                    Image(systemName: "sparkles")
                }
                Label {
                    Text("メルマガ・ブログをKindleに届けたい場合は「配信」タブから（Googleスプレッドシート版と連携）")
                } icon: {
                    Image(systemName: "paperplane")
                }
            }
        }
    }
}
