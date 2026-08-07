import AppKit
import Combine
import Foundation
import KindleLifeCore
import UserNotifications

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var books: [Book] = []
    @Published var highlights: [Highlight] = []
    @Published var tasks: [TaskRow] = []
    @Published var statusMessage: String = ""
    @Published var isSyncing = false
    @Published var isRunningTasks = false
    @Published var lastError: String?

    let store: Store
    let sync: SyncService
    let engine: TaskEngine

    private let usbWatcher = USBWatcher()
    private var mtpPullInProgress = false
    private var folderWatcher: DispatchSourceFileSystemObject?
    private var folderWatcherFD: Int32 = -1
    private var debounceTask: Task<Void, Never>?
    private var lastImportedFingerprint: String?

    // MARK: 設定（UserDefaults / Keychain）

    var providerKind: AIProviderKind {
        get { AIProviderKind(rawValue: UserDefaults.standard.string(forKey: "providerKind") ?? "gemini") ?? .gemini }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "providerKind"); objectWillChange.send() }
    }
    var modelName: String {
        get { UserDefaults.standard.string(forKey: "modelName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "modelName") }
    }
    var autoExecute: Bool {
        get { UserDefaults.standard.object(forKey: "autoExecute") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoExecute"); objectWillChange.send() }
    }
    var taskKeyword: String {
        get {
            let k = UserDefaults.standard.string(forKey: "taskKeyword") ?? "タスク"
            return k.isEmpty ? "タスク" : k
        }
        set { UserDefaults.standard.set(newValue, forKey: "taskKeyword") }
    }
    var watchFolder: String {
        get { UserDefaults.standard.string(forKey: "watchFolder") ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: "watchFolder")
            objectWillChange.send()
            startFolderWatcher()
        }
    }

    // GASブリッジ（配信シート連携）
    @Published var bridgeStatus: String = ""

    var bridgeURL: String {
        get { UserDefaults.standard.string(forKey: "bridgeURL") ?? "" }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "bridgeURL")
            objectWillChange.send()
        }
    }

    /// ブリッジの合言葉。初回に生成してGAS側へ登録する。
    /// （送信先は本人のKindleに限定されるため、Keychainでなく設定に保存で足りる）
    var bridgeToken: String {
        if let t = UserDefaults.standard.string(forKey: "bridgeToken"), !t.isEmpty { return t }
        let bytes = (0..<24).map { _ in UInt8.random(in: 0...255) }
        let t = bytes.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(t, forKey: "bridgeToken")
        return t
    }

    func makeBridge() -> BridgeClient? {
        BridgeClient(urlString: bridgeURL, token: bridgeToken)
    }

    /// URL保存時: トークン登録(init) → 疎通確認(ping)
    func connectBridge() async {
        guard let bridge = makeBridge() else {
            bridgeStatus = bridgeURL.isEmpty ? "" : "URLが正しくありません（https://script.google.com/… を貼ってください）"
            return
        }
        bridgeStatus = "接続中…"
        do {
            try await bridge.initialize()
            let version = try await bridge.ping()
            bridgeStatus = "✅ 連携済み（シート側 v\(version)）"
        } catch {
            bridgeStatus = "❌ " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    func dismissTask(_ id: Int64) {
        try? store.dismissTask(id)
        reload()
    }

    func apiKey(for kind: AIProviderKind) -> String {
        Keychain.load(account: kind.keychainAccount)
    }

    func setAPIKey(_ key: String, for kind: AIProviderKind) {
        Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines), account: kind.keychainAccount)
        objectWillChange.send()
    }

    private func makeClient() -> AIClient {
        AIClient(kind: providerKind, model: modelName, apiKey: apiKey(for: providerKind))
    }

    // MARK: 初期化

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KindleLife")
        do {
            self.store = try Store(path: dir.appendingPathComponent("kindlelife.db").path)
        } catch {
            fatalError("DB初期化に失敗: \(error)")
        }
        self.sync = SyncService(store: store)
        self.engine = TaskEngine(store: store)

        reload()
        observeVolumeMounts()
        startFolderWatcher()
        startUSBWatcher()
        requestNotificationPermission()

        // 起動時: 取り残しタスクを復旧 → マウント済みKindle・監視フォルダの取りこぼしを拾う → 待機中を実行
        try? store.recoverStuckTasks()
        Task {
            await self.autoSync(reason: "起動時チェック")
            if self.autoExecute {
                await self.runPendingTasks()
            }
        }
    }

    func reload() {
        books = (try? store.books()) ?? []
        highlights = (try? store.highlights()) ?? []
        tasks = (try? store.tasks()) ?? []
    }

    // MARK: 同期

    /// /Volumes と監視フォルダを見て、新しいものがあれば取り込む
    func autoSync(reason: String) async {
        var candidates: [URL] = []
        if let mounted = SyncService.findMountedClippings() {
            candidates.append(mounted)
        }
        if !watchFolder.isEmpty,
           let latest = SyncService.latestClippingsFile(in: URL(fileURLWithPath: watchFolder)) {
            candidates.append(latest)
        }
        guard !candidates.isEmpty else { return }
        for url in candidates {
            await importFile(url, auto: true)
        }
    }

    /// ファイル取り込み（手動/自動共通）。auto=trueなら同一内容の再取り込みをスキップ
    func importFile(_ url: URL, auto: Bool = false) async {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs?[.size] as? Int) ?? 0
        let fingerprint = "\(url.path)|\(mtime)|\(size)"
        if auto, fingerprint == lastImportedFingerprint { return }

        isSyncing = true
        statusMessage = "取り込み中: \(url.lastPathComponent)"
        defer { isSyncing = false }

        do {
            let stats = try sync.importFile(url, taskKeyword: taskKeyword)
            lastImportedFingerprint = fingerprint
            reload()
            lastError = nil
            let summary = "新規ハイライト \(stats.newHighlights)・メモ更新 \(stats.newOrUpdatedNotes)・新タスク \(stats.newTasks)"
            statusMessage = "同期完了（\(summary)）"
            if stats.newHighlights > 0 || stats.newTasks > 0 {
                notify(title: "Kindle Life: 同期完了", body: summary)
            }
            if autoExecute {
                await runPendingTasks()
            }
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            lastError = msg
            statusMessage = "取り込み失敗: \(msg)"
        }
    }

    // MARK: タスク実行

    func runPendingTasks() async {
        let pending = (try? store.pendingTaskIds()) ?? []
        guard !pending.isEmpty else { return }
        guard !apiKey(for: providerKind).isEmpty else {
            statusMessage = "タスク\(pending.count)件が待機中（APIキー未設定のため実行できません）"
            return
        }
        isRunningTasks = true
        statusMessage = "AIタスクを実行中…（\(pending.count)件）"
        reload()
        let client = makeClient()
        defer { isRunningTasks = false }
        guard !client.apiKey.isEmpty else {
            statusMessage = "タスク\(pending.count)件が待機中（APIキーを読み取れませんでした。ダイアログで「常に許可」を押すか、設定でキーを貼り直してください）"
            return
        }
        let result = await engine.runPending(client: client, bridge: makeBridge())
        reload()
        statusMessage = "タスク実行: 完了\(result.done)件" + (result.failed > 0 ? "・失敗\(result.failed)件" : "")
        if result.done > 0 {
            notify(title: "Kindle Life: タスク完了", body: "\(result.done)件のタスクが完了しました")
        }
    }

    func rerunTask(_ id: Int64) {
        try? store.resetTask(id)
        reload()
        Task { await runPendingTasks() }
    }

    // MARK: MTP（現行世代Kindle: マウントされない機種の吸い出し）

    /// 同梱のkindle-pullヘルパ（libmtp）。同梱なしビルドではnil
    static var mtpHelperPath: String? {
        let p = Bundle.main.bundlePath + "/Contents/MacOS/kindle-pull"
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    private func startUSBWatcher() {
        usbWatcher.onKindleAttached = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.pullFromMTP()
            }
        }
        usbWatcher.start()
    }

    /// KindleからMy Clippings.txtをMTPで吸い出して取り込む。
    /// 端末の準備・他プロセスとのセッション競合に備えてリトライする
    func pullFromMTP() async {
        guard !mtpPullInProgress else { return }
        guard let helper = Self.mtpHelperPath else {
            // 同梱なしビルド（旧世代機なら/Volumes経由で拾えるので何もしない）
            return
        }
        mtpPullInProgress = true
        defer { mtpPullInProgress = false }
        statusMessage = "Kindleを検出。ハイライトを取得中…"

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kindlelife-clippings-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 接続直後は端末側の準備ができていないことがある → 少し待ってから開始
        try? await Task.sleep(nanoseconds: 3_000_000_000)

        var lastExit: Int32 = -1
        for attempt in 1...4 {
            lastExit = await Self.runHelper(helper, args: ["My Clippings.txt", tmp.path])
            if lastExit == 0 { break }
            statusMessage = "Kindleに接続中…（再試行 \(attempt)/4）"
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
        if lastExit == 0 {
            await importFile(tmp)
        } else {
            statusMessage = lastExit == 2
                ? "Kindleと通信できませんでした（他のツールが使用中の可能性。挿し直すと再取得します）"
                : "ハイライトの取得に失敗しました（終了コード\(lastExit)）"
        }
    }

    private nonisolated static func runHelper(_ path: String, args: [String]) async -> Int32 {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    p.waitUntilExit()
                    cont.resume(returning: p.terminationStatus)
                } catch {
                    cont.resume(returning: -1)
                }
            }
        }
    }

    // MARK: 監視

    private func observeVolumeMounts() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let volURL = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            let clippings = volURL.appendingPathComponent("documents/My Clippings.txt")
            guard FileManager.default.fileExists(atPath: clippings.path) else { return }
            Task { @MainActor [weak self] in
                await self?.importFile(clippings, auto: true)
            }
        }
    }

    private func startFolderWatcher() {
        folderWatcher?.cancel()
        folderWatcher = nil
        if folderWatcherFD >= 0 {
            close(folderWatcherFD)
            folderWatcherFD = -1
        }
        guard !watchFolder.isEmpty else { return }
        let fd = open(watchFolder, O_EVTONLY)
        guard fd >= 0 else { return }
        folderWatcherFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            // 書き込み完了を待って少し遅らせて取り込む
            self.debounceTask?.cancel()
            self.debounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.autoSync(reason: "監視フォルダ更新")
            }
        }
        src.resume()
        folderWatcher = src
    }

    // MARK: 通知

    private func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundlePath.hasSuffix(".app") else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundlePath.hasSuffix(".app") else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
