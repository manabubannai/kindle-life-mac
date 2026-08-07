import SwiftUI
import KindleLifeCore

/// 配信タブ: GAS版Kindle Life（スプレッドシート）との連携。
/// 連携すると、タスクの「Kindleに送って」が実送信になる。
struct DeliveryView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("sheetURL") private var sheetURL = ""
    @State private var bridgeURLField = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Text("メルマガ・ブログのKindle配信は、Googleスプレッドシート版のKindle Lifeが24時間担当します（Macがスリープ中でも届く仕組み）。ここでシートと連携すると、読書中のメモ「この記事をKindleに送って タスク」が実際の送信になります。")
                    .foregroundStyle(.secondary)
            }

            Section("シート連携（Webアプリ）") {
                TextField("WebアプリのURL", text: $bridgeURLField,
                          prompt: Text("https://script.google.com/macros/s/…/exec"))
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("接続") {
                        state.bridgeURL = bridgeURLField
                        Task { await state.connectBridge() }
                    }
                    .disabled(bridgeURLField.trimmingCharacters(in: .whitespaces).isEmpty)
                    if !state.bridgeStatus.isEmpty {
                        Text(state.bridgeStatus)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("""
                URLの取得: シートのメニュー「Kindle Life → 📱 Macアプリ連携」。
                まだデプロイしていない場合は、シートの「拡張機能 → Apps Script → デプロイ → 新しいデプロイ → 種類: ウェブアプリ（自分として実行 / 全員）」で一度だけデプロイし、表示されたURLをここに貼ります。
                """)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("あなたのKindle Lifeシート") {
                TextField("スプレッドシートのURL", text: $sheetURL,
                          prompt: Text("https://docs.google.com/spreadsheets/…"))
                    .textFieldStyle(.roundedBorder)
                Button("シートを開く（購読の追加・変更はこちら）") {
                    if let url = URL(string: sheetURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .disabled(URL(string: sheetURL)?.scheme?.hasPrefix("http") != true)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("配信")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            bridgeURLField = state.bridgeURL
            if !state.bridgeURL.isEmpty, state.bridgeStatus.isEmpty {
                Task { await state.connectBridge() }
            }
        }
    }
}
