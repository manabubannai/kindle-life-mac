import SwiftUI
import KindleLifeCore

/// 配信タブ: GAS版Kindle Life（スプレッドシート）との連携。
/// 連携すると、タスクの「Kindleに送って」が実送信になる。
struct DeliveryView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("sheetURL") private var sheetURL = ""
    @State private var bridgeCodeField = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Text("メルマガ・ブログのKindle配信は、Googleスプレッドシート版のKindle Lifeが24時間担当します（Macがスリープ中でも届く仕組み）。ここでシートと連携すると、読書中のメモ「この記事をKindleに送って タスク」が実際の送信になります。")
                    .foregroundStyle(.secondary)
            }

            Section("シート連携") {
                TextField("連携コード", text: $bridgeCodeField,
                          prompt: Text("KL1.…（シートのメニュー「📱 Macアプリ連携」で表示）"))
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("接続") {
                        state.bridgeCode = bridgeCodeField
                        Task { await state.connectBridge() }
                    }
                    .disabled(bridgeCodeField.trimmingCharacters(in: .whitespaces).isEmpty)
                    if !state.bridgeStatus.isEmpty {
                        Text(state.bridgeStatus)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("シートのメニュー「Kindle Life → 📱 Macアプリ連携」を1回実行すると連携コードが表示されるので、それをここに貼るだけです。")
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
            bridgeCodeField = state.bridgeCode
            if !state.bridgeCode.isEmpty, state.bridgeStatus.isEmpty {
                Task { await state.connectBridge() }
            }
        }
    }
}
