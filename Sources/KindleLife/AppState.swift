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
        let result = await engine.runPending(client: client)
        isRunningTasks = false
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
