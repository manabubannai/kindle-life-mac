import SwiftUI

/// 配信タブ（Phase 3 で GASブリッジと接続予定のプレースホルダ）。
/// 現状は、既存のGAS版Kindle Life（スプレッドシート）への入口だけを提供する。
struct DeliveryView: View {
    @AppStorage("sheetURL") private var sheetURL = ""

    var body: some View {
        Form {
            Section {
                Text("メルマガ・ブログのKindle配信は、Googleスプレッドシート版のKindle Lifeが24時間動いて担当します（Macがスリープ中でも届く仕組み）。このタブからの購読管理は次のバージョンで対応予定です。")
                    .foregroundStyle(.secondary)
            }
            Section("あなたのKindle Lifeシート") {
                TextField("スプレッドシートのURL", text: $sheetURL, prompt: Text("https://docs.google.com/spreadsheets/…"))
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
    }
}
