import MultipeerConnectivity
import SwiftUI

@main
struct PistachioApp: App {
    @State private var store = LedgerStore()
    @State private var peers = PeerSyncService()

    init() {
        BudgetAlerts.install()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(peers)
        }
    }
}

/// Holds a sync that arrived by file or from a nearby phone until the user decides.
struct PendingSync: Identifiable {
    let id = UUID()
    var preview: SyncPreview
    /// Set when it came from a nearby phone, so we can offer to send ours back.
    var replyPeerName: String? = nil
    var replyPeer: MCPeerID? = nil

    /// Builds the preview for whatever the nearby service just received.
    @MainActor
    static func fromNearby(_ peers: PeerSyncService, store: LedgerStore) throws -> PendingSync? {
        guard let incoming = peers.incoming else { return nil }
        return PendingSync(preview: try store.preview(incoming.bundle),
                           replyPeerName: peers.displayName(incoming.fromPeer),
                           replyPeer: incoming.fromPeer)
    }
}

struct RootView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(PeerSyncService.self) private var peers
    @State private var router = AppRouter()
    @State private var importError: String?

    var body: some View {
        Group {
            if store.household == nil {
                OnboardingView()
            } else {
                MainTabView()
            }
        }
        .environment(router)
        .onOpenURL { url in openSyncFile(url) }
        .onChange(of: peers.incoming?.id) { _, _ in
            // While the Sync screen is open it shows the preview itself.
            guard !peers.isSyncScreenVisible else { return }
            do {
                if let pending = try PendingSync.fromNearby(peers, store: store) {
                    router.sheet = .syncPreview(pending)
                }
            } catch {
                importError = error.localizedDescription
                peers.incoming = nil
            }
        }
        .alert("Sync not applied", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    private func openSyncFile(_ url: URL) {
        guard store.household != nil else {
            importError = "Set up or join the household first, then open the sync file again."
            return
        }
        do {
            // Shown through the app's single sheet slot, so it replaces whatever sheet is open
            // (Settings, Add expense...) instead of being dropped silently behind it.
            router.sheet = .syncPreview(PendingSync(preview: try store.preview(try SyncFile.read(url))))
        } catch {
            router.sheet = nil
            importError = error.localizedDescription
        }
    }
}

/// App-wide sheets, so any screen can open "Add expense", "Import" or "Sync" the same way.
@MainActor
@Observable
final class AppRouter {
    enum Sheet: Identifiable {
        case addExpense, importStatement, sync, settings
        /// A sync received from a file or a nearby phone, waiting for Accept or Reject.
        case syncPreview(PendingSync)
        var id: String {
            switch self {
            case .addExpense: return "addExpense"
            case .importStatement: return "importStatement"
            case .sync: return "sync"
            case .settings: return "settings"
            case .syncPreview(let pending): return "syncPreview-\(pending.id)"
            }
        }
    }
    var sheet: Sheet?
    var selectedTab: AppTab = .home
    /// Set by the dashboard to open Activity already filtered (for example to one category).
    var activityRequest: ActivityRequest?

    struct ActivityRequest: Equatable {
        var month: String
        var filter: ExpenseFilter
    }

    func showActivity(month: String, filter: ExpenseFilter) {
        activityRequest = ActivityRequest(month: month, filter: filter)
        selectedTab = .activity
    }
}

enum AppTab: Hashable {
    case home, activity, settle, insights, search
}

struct MainTabView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(PeerSyncService.self) private var peers
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.selectedTab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                DashboardView()
            }
            Tab("Activity", systemImage: "list.bullet.rectangle.portrait", value: AppTab.activity) {
                TransactionsView()
            }
            Tab("Settle", systemImage: "arrow.left.arrow.right.circle", value: AppTab.settle) {
                SettleView()
            }
            .badge(pendingForMe)
            Tab("Insights", systemImage: "sparkles", value: AppTab.insights) {
                InsightsView()
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        .minimizingTabBar()
        .sheet(item: $router.sheet, onDismiss: {
            // A nearby sync that was shown here has been answered or dismissed.
            if !peers.isSyncScreenVisible { peers.incoming = nil }
        }) { sheet in
            switch sheet {
            case .addExpense: ExpenseEditorView(expense: store.newExpense(), isNew: true)
            case .importStatement: StatementImportView()
            case .sync: SyncView()
            case .settings: SettingsView()
            case .syncPreview(let pending): SyncPreviewSheet(pending: pending)
            }
        }
        .environment(router)
    }

    /// Settlements waiting for this member's confirmation, shown as a tab badge.
    private var pendingForMe: Int {
        store.settlements.filter { !$0.isConfirmed && $0.needsConfirmation(from: store.me) }.count
    }
}

/// Toolbar shared by the main tabs: add menu, and the profile button that opens Settings.
struct MainToolbar: ToolbarContent {
    var router: AppRouter
    var emoji: String

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { router.sheet = .settings } label: {
                Text(emoji)
                    .font(.title3)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Settings and profile")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { router.sheet = .sync } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .accessibilityLabel("Sync with household")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Add expense", systemImage: "square.and.pencil") { router.sheet = .addExpense }
                Button("Import statement", systemImage: "doc.text.viewfinder") { router.sheet = .importStatement }
            } label: {
                Image(systemName: "plus")
            } primaryAction: {
                router.sheet = .addExpense
            }
            .accessibilityLabel("Add")
            .accessibilityHint("Tap to add an expense, hold for more options")
        }
    }
}
