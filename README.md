# Kindle Life for Mac

Kindleのハイライトを取り込んで付箋ウォールで眺め、ハイライトに付けたメモの中の「タスク」をAIが自動実行するmacOSアプリ。
メルマガ・ブログのKindle配信は[GAS版Kindle Life](https://github.com/manabubannai/kindle-life-app)が24時間担当し、本アプリはその手元側の相棒になる（設計は kindle-life-app リポジトリの `docs/mac-app-design.md`）。

## 機能

- **ハイライト同期**: `My Clippings.txt` を取り込み（旧世代KindleはUSB接続で自動 / ファイルのドロップ・⌘I / 監視フォルダ）
- **付箋ウォール**: ハイライトを新しい順にカード表示。メモ付き・タスクで絞り込み、全文検索
- **AIタスク実行**: ハイライトに付けたメモに「タスク」と書いておくと、同期した瞬間にAI（Gemini / Claude、自分のAPIキー）が実行して結果を表示

## ビルド・実行

Xcode不要（Command Line Toolsのみ）。

```bash
swift run KindleLife            # 開発実行
swift run KindleLifeSelfTest    # パーサ等の自己検証
./build.sh                      # dist/Kindle Life.app を作成
```

## 設計メモ

- 依存ゼロ（SwiftUI + OS同梱SQLite + URLSession のみ）
- APIキーはKeychain保存。ハイライトはローカルSQLite（`~/Library/Application Support/KindleLife/`）から出ない
- AIへの指示として扱うのは「ユーザーのメモ」だけ。書籍本文はデータであり、本文中の命令には従わない
- 現行世代のKindle（MTP機）はmacOSにマウントされないため、`My Clippings.txt` の手動取り込みか監視フォルダ連携を使う（ネイティブMTP対応は今後の課題）
