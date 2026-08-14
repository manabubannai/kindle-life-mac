# Kindle Life for Mac

Kindleのハイライトを付箋ウォールで眺め、メモに「タスク」と書いたものが やることリストに並ぶmacOSアプリ。
メルマガ・ブログのKindle配信は[GAS版Kindle Life](https://github.com/manabubannai/kindle-life-app)が24時間担当し、本アプリはその手元側の相棒。

## 機能

- **ハイライト同期**: `My Clippings.txt` を取り込み（KindleをUSB接続して自動 / ファイルのドロップ・⌘I / 監視フォルダ）。現行世代のKindle（MTP機）も同梱ヘルパで挿すだけ吸い出しに対応
- **付箋ウォール**: ハイライトを新しい順にカード表示。メモ付き・タスクで絞り込み、全文検索
- **タスク**: ハイライトのメモに「タスク」と書いておくと、タスクタブに一覧表示。読書中に本へ書き込んだやることが、同期した瞬間リストになる

## インストール

[Releases](https://github.com/manabubannai/kindle-life-mac/releases) から最新の `Kindle.Life.dmg` をダウンロードし、`Kindle Life.app` をアプリケーションフォルダへドラッグ。
Developer ID署名 + Apple公証済み。

## ビルド・実行

Xcode不要（Command Line Toolsのみ）。

```bash
swift run KindleLife            # 開発実行
swift run KindleLifeSelfTest    # パーサ等の自己検証
./build.sh                      # dist/Kindle Life.app を作成
```

## 設計メモ

- 依存ゼロ（SwiftUI + OS同梱SQLite のみ）
- ハイライトはローカルSQLite（`~/Library/Application Support/KindleLife/`）から出ない。ネットワーク通信なし
- Kindleがメモの編集途中版を多数記録する問題は「同一位置は最新だけ採用」で統合
- MTP吸い出しヘルパは libmtp を同梱（`mtp/kindle_pull.c`）

## ライセンス

MIT
