import SwiftUI
import KindleLifeCore

@main
struct KindleLifeApp: App {
    @StateObject private var state = AppState.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 900, minHeight: 600)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("My Clippings.txt を取り込む…") {
                    NotificationCenter.default.post(name: .klOpenImporter, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command])
                Button("Kindle / 監視フォルダを今すぐ同期") {
                    Task { await AppState.shared.autoSync(reason: "手動") }
                }
                .keyboardShortcut("r", modifiers: [.command])
            }
        }
    }
}

extension Notification.Name {
    static let klOpenImporter = Notification.Name("klOpenImporter")
}

enum SidebarItem: Hashable {
    case wall
    case tasks
    case delivery
    case settings
    case book(Int64)
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var selection: SidebarItem? = .wall
    @State private var showImporter = false
    @State private var showOnboarding = !UserDefaults.standard.bool(forKey: "onboardingDone")

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    Label("ハイライト", systemImage: "square.grid.2x2").tag(SidebarItem.wall)
                    Label {
                        Text("タスク")
                    } icon: {
                        Image(systemName: "sparkles")
                    }
                    .badge(state.tasks.filter { $0.status == .pending || $0.status == .running }.count)
                    .tag(SidebarItem.tasks)
                    Label("配信", systemImage: "paperplane").tag(SidebarItem.delivery)
                    Label("設定", systemImage: "gearshape").tag(SidebarItem.settings)
                }
                Section("本") {
                    ForEach(state.books) { book in
                        Label {
                            Text(book.title).lineLimit(1)
                        } icon: {
                            Image(systemName: "book.closed")
                        }
                        .badge(book.highlightCount)
                        .tag(SidebarItem.book(book.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            detailView
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if state.isSyncing || state.isRunningTasks {
                            ProgressView().controlSize(.small)
                        }
                        Button {
                            Task { await state.autoSync(reason: "手動") }
                        } label: {
                            Label("同期", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .help("Kindle（/Volumes）と監視フォルダから取り込む")
                        Button {
                            showImporter = true
                        } label: {
                            Label("ファイルから取り込み", systemImage: "square.and.arrow.down")
                        }
                        .help("My Clippings.txt を選んで取り込む")
                    }
                }
        }
        .safeAreaInset(edge: .bottom) {
            if !state.statusMessage.isEmpty {
                HStack(spacing: 8) {
                    if state.isSyncing || state.isRunningTasks {
                        ProgressView().controlSize(.mini)
                    }
                    Text(state.statusMessage)
                        .font(.callout)
                        .foregroundStyle(state.lastError == nil ? .secondary : Color.red)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.bar)
            }
        }
        .sheet(isPresented: $showOnboarding, onDismiss: {
            UserDefaults.standard.set(true, forKey: "onboardingDone")
        }) {
            OnboardingView(isPresented: $showOnboarding)
                .environmentObject(state)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text]) { result in
            if case .success(let url) = result {
                let ok = url.startAccessingSecurityScopedResource()
                Task {
                    await state.importFile(url)
                    if ok { url.stopAccessingSecurityScopedResource() }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .klOpenImporter)) { _ in
            showImporter = true
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    await state.importFile(url)
                }
            }
            return true
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection {
        case .wall, .none:
            WallView(bookId: nil)
        case .book(let id):
            WallView(bookId: id)
        case .tasks:
            TasksView()
        case .delivery:
            DeliveryView()
        case .settings:
            SettingsView()
        }
    }
}
