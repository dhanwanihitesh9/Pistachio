import MultipeerConnectivity
import SwiftUI
import UniformTypeIdentifiers

/// Two ways to sync, both serverless:
/// - Nearby: phones find each other over Bluetooth / peer-to-peer Wi-Fi. Only phones with
///   the same household id appear.
/// - File: share a `.hhsync` file by AirDrop, WhatsApp, email or Files, and open it on the
///   other phone.
/// Either way the receiving phone previews the changes and applies them only on Accept.
struct SyncView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(PeerSyncService.self) private var peers
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var importError: String?
    @State private var pending: PendingSync?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Household", value: store.household?.id ?? "")
                    ForEach(store.members.filter { $0.id != store.me }) { m in
                        LabeledContent("\(m.emoji) \(m.name)",
                                       value: store.lastSync[m.id].map { "synced \($0.formatted(.relative(presentation: .named)))" } ?? "never synced")
                    }
                } footer: {
                    if store.members.count < 2 {
                        Text("You're the only member so far. Ask the other person to install the app, choose Join household and type \(store.household?.id ?? "the household ID"). Then sync here.")
                    }
                }

                Section {
                    if peers.isRunning {
                        if peers.peers.isEmpty {
                            HStack {
                                ProgressView()
                                Text("Looking for members nearby. Open this screen on their phone too.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(peers.peers) { peer in peerRow(peer) }
                    } else {
                        Button("Search for nearby members") { startNearby() }
                    }
                } header: {
                    Text("Nearby (Bluetooth / Wi-Fi)")
                } footer: {
                    Text(peers.status)
                }

                Section {
                    ShareFileButton(title: "Share sync file (AirDrop, WhatsApp…)", systemImage: "square.and.arrow.up") {
                        guard let bundle = store.makeBundle() else { throw SyncError.unreadable }
                        return try SyncFile.write(bundle)
                    }
                    Button { showImporter = true } label: {
                        Label("Open a sync file", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("By file")
                } footer: {
                    Text("Files received by AirDrop open in the app automatically. The file holds your household's expenses, so share it only with members.")
                }
            }
            .navigationTitle("Sync")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                peers.isSyncScreenVisible = true
                startNearby()
            }
            .onDisappear { peers.isSyncScreenVisible = false }
            .onChange(of: peers.incoming?.id) { _, _ in
                do {
                    if let next = try PendingSync.fromNearby(peers, store: store) { pending = next }
                } catch {
                    importError = error.localizedDescription
                    peers.incoming = nil
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.householdSync, .json, .data]) { result in
                switch result {
                case .success(let url):
                    do { pending = PendingSync(preview: try store.preview(try SyncFile.read(url))) }
                    catch { importError = error.localizedDescription }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .sheet(item: $pending, onDismiss: { peers.incoming = nil }) { SyncPreviewSheet(pending: $0) }
            .alert("Sync not applied", isPresented: Binding(get: { importError != nil || peers.lastError != nil },
                                                           set: { if !$0 { importError = nil; peers.lastError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? peers.lastError ?? "")
            }
        }
    }

    private func startNearby() {
        guard let household = store.household, let profile = store.profile else { return }
        peers.start(householdID: household.id, memberName: profile.name)
    }

    private func peerRow(_ peer: PeerSyncService.NearbyPeer) -> some View {
        HStack {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.variableColor.iterative, isActive: peer.state == .connecting)
                .frame(width: 36)
            VStack(alignment: .leading) {
                Text(peer.memberName)
                Text(stateText(peer.state)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch peer.state {
            case .connected:
                Button("Send my changes") {
                    if let bundle = store.makeBundle() { peers.send(bundle, to: peer.peerID) }
                }
                .glassButton(prominent: true)
            case .connecting:
                ProgressView()
            default:
                Button("Connect") { peers.connect(peer) }
                    .glassButton()
            }
        }
    }

    private func stateText(_ state: MCSessionState) -> String {
        switch state {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        default: return "Nearby"
        }
    }
}

struct SyncPreviewSheet: View {
    @Environment(LedgerStore.self) private var store
    @Environment(PeerSyncService.self) private var peers
    @Environment(\.dismiss) private var dismiss
    var pending: PendingSync
    @State private var error: String?

    var body: some View {
        let p = pending.preview
        NavigationStack {
            List {
                Section {
                    Text("\(p.bundle.senderName) wants to sync")
                        .font(.headline)
                    Text("Sent \(p.bundle.sentAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if p.isEmpty {
                    Section {
                        Label("You already have everything from \(p.bundle.senderName).", systemImage: "checkmark.circle")
                    }
                } else {
                    Section("Changes") {
                        row("Expenses", p.expenses)
                        row("Settlements", p.settlements)
                        row("Budgets", p.budgets)
                        row("AI insights", p.insights)
                        row("Cards and accounts", p.accounts)
                        row("Savings goals", p.goals)
                        if !p.newMembers.isEmpty {
                            Label("New member: \(p.newMembers.map(\.name).joined(separator: ", "))", systemImage: "person.badge.plus")
                        }
                        if p.householdSettingsChanged {
                            Label("Household settings (name, currency or default split)", systemImage: "house")
                        }
                    }
                    Section {
                        Text("If you both edited the same expense, the most recent edit is kept. Deleted expenses are removed here too.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Review sync")
            .toolbarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let replyTo = pending.replyPeerName, let peer = pending.replyPeer {
                        Button {
                            accept()
                            if let bundle = store.makeBundle() { peers.send(bundle, to: peer) }
                        } label: {
                            Text("Accept and send mine to \(replyTo)").frame(maxWidth: .infinity)
                        }
                        .glassButton(prominent: true)
                    }
                    Button {
                        accept()
                    } label: {
                        Text(p.isEmpty ? "Done" : "Accept").frame(maxWidth: .infinity)
                    }
                    .glassButton(prominent: pending.replyPeer == nil)
                    Button("Reject", role: .destructive) { dismiss() }
                        .frame(minHeight: 44)
                }
                .controlSize(.large)
                .padding()
                // Opaque, so rows scrolling underneath don't show through the buttons
                // (the iPad form sheet is short enough that they always did).
                .background(Color(.systemGroupedBackground))
            }
            .alert("Couldn't apply the sync", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled()
        .presentationSizing(.page)
    }

    private func row(_ title: String, _ c: ChangeCount) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(c.total == 0 ? "no changes" : [
                c.added > 0 ? "\(c.added) new" : nil,
                c.updated > 0 ? "\(c.updated) updated" : nil,
                c.deleted > 0 ? "\(c.deleted) deleted" : nil,
            ].compactMap { $0 }.joined(separator: ", "))
            .foregroundStyle(.secondary)
        }
    }

    private func accept() {
        do {
            try store.accept(pending.preview)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
