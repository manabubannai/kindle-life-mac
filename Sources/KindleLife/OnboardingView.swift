import SwiftUI
import KindleLifeCore

/// 初回起動時の2ステップ・オンボーディング。
/// 目標: 説明なしで「Kindleを挿すだけ」まで案内しきる
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @Binding var isPresented: Bool
    @State private var step = 0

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
                    ForEach(0..<2, id: \.self) { i in
                        Circle()
                            .fill(i == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                Button(step == 1 ? "はじめる" : "次へ") {
                    if step == 1 {
                        isPresented = false
                    } else {
                        step += 1
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 400)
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
                読書中にハイライトへ付けたメモに「タスク」と書くと、
                やることリストとして一覧に並びます。
                """)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            }
        default:
            VStack(alignment: .leading, spacing: 16) {
                Text("あとはKindleを挿すだけ")
                    .font(.title.bold())
                Label {
                    Text("KindleをUSBケーブルでこのMacにつなぐと、ハイライトが自動で取り込まれます（Finderに表示されない機種でもOK）")
                } icon: {
                    Image(systemName: "cable.connector")
                }
                Label {
                    Text("読書中、ハイライトにメモを付けて「タスク」と書いておくと、「タスク」タブに集まります。\n例: 「この理論の反対意見を調べる タスク」")
                } icon: {
                    Image(systemName: "checklist")
                }
            }
        }
    }
}
