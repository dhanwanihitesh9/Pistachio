import SwiftUI
import UniformTypeIdentifiers

/// Pick a statement → read text on the phone → AI (or the local CSV reader) pulls out
/// transactions → the user reviews each one, sets who paid and the split, and saves.
struct StatementImportView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private enum Stage {
        case pick
        case password(URL)
        case working(String)
        case review
        case failed(String)
    }

    @State private var stage: Stage = .pick
    @State private var showPicker = false
    @State private var password = ""
    @State private var fileName = ""
    @State private var drafts: [DraftTransaction] = []
    /// Chosen before upload and applied to every extracted line, as in the web app.
    @State private var defaultAccount: UUID?
    @State private var defaultPayer: MemberID = ""
    /// Set while the AI permission prompt is up; runs the AI step once the person allows it.
    @State private var pendingAIConsent: (() -> Void)?

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .pick:
                    pickView
                case .password(let url):
                    passwordView(url)
                case .working(let message):
                    VStack(spacing: 16) {
                        ProgressView().controlSize(.large)
                        Text(message)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                        Text("Large statements can take a minute.").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding()
                    .animation(.default, value: message)
                case .review:
                    ReviewTransactionsView(drafts: $drafts, fileName: fileName) { dismiss() }
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Couldn't read the statement", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try another file") { stage = .pick; showPicker = true }
                    }
                }
            }
            .navigationTitle("Import statement")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .fileImporter(isPresented: $showPicker,
                          allowedContentTypes: [.pdf, .commaSeparatedText, .plainText, .image, .text]) { result in
                switch result {
                case .success(let url): Task { await load(url) }
                case .failure(let error): stage = .failed(error.localizedDescription)
                }
            }
        }
        .aiConsentPrompt(pending: $pendingAIConsent, use: .statement, configuration: store.aiConfiguration) {
            stage = .failed("Nothing was sent. Without AI, Pistachio can only read CSV statements. Export a CSV from your bank, or allow AI next time.")
        }
        .interactiveDismissDisabled(isReviewing)
        .onAppear { if defaultPayer.isEmpty { defaultPayer = store.me } }
    }

    private var isReviewing: Bool {
        if case .review = stage { return true }
        return false
    }

    private var pickView: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "doc.text.viewfinder")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 110, height: 110)
                    .background { HeroBackground() }
                    .clipShape(.rect(cornerRadius: 30))
                    .padding(.top, 24)
                VStack(spacing: 8) {
                    Text("Import a statement").font(.title2.weight(.bold))
                    Text("Credit card or bank statements as PDF (password protected and scanned too), CSV or a photo.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Apply to every line").font(.subheadline.weight(.semibold))
                    Picker("Paid by", selection: $defaultPayer) {
                        ForEach(store.members) { m in Text("\(m.emoji) \(store.name(m.id))").tag(m.id) }
                    }
                    .pickerStyle(.segmented)
                    AccountPicker(title: "Statement card", selection: $defaultAccount)
                    Text("You can still change any line while reviewing.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .card()
                VStack(alignment: .leading, spacing: 14) {
                    step("1", "Text is read on this phone", "PDFs and photos are read with on-device text recognition.")
                    step("2", "AI picks out the transactions", "Only the statement text goes to the AI endpoint in Settings. CSV files are read without AI when possible.")
                    step("3", "You review and split", "Tick what to keep, set who paid and the split, then save.")
                }
                .card()
                Button {
                    showPicker = true
                } label: {
                    Label("Choose file", systemImage: "folder").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .glassButton(prominent: true)
                .controlSize(.large)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    private func step(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.subheadline.weight(.bold))
                .frame(width: 28, height: 28)
                .background(Color.accentColor.opacity(0.15), in: .circle)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func passwordView(_ url: URL) -> some View {
        Form {
            Section {
                SecureField("Statement password", text: $password)
            } footer: {
                Text("Banks often protect statements with part of your card number or date of birth. The password is used once and not stored.")
            }
            Button("Unlock") { Task { await load(url) } }.disabled(password.isEmpty)
        }
    }

    @MainActor
    private func load(_ url: URL) async {
        fileName = url.lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        // Copy out of the security scope so a password retry can reopen it.
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
        if url != local {
            try? FileManager.default.removeItem(at: local)
            try? FileManager.default.copyItem(at: url, to: local)
        }
        let source = FileManager.default.fileExists(atPath: local.path) ? local : url

        do {
            stage = .working("Reading \(fileName)…")
            let text = try await StatementTextExtractor.extract(from: source, password: password.isEmpty ? nil : password)
            password = ""
            var parsed: [ParsedTransaction] = []
            if StatementTextExtractor.isCSV(source) {
                parsed = CSVStatementParser.parse(text)
            }
            if parsed.isEmpty {
                _ = try AIService.makeClient(store.aiConfiguration) // fail early if AI isn't set up
                guard AIConsent.isGranted(for: store.aiConfiguration) else {
                    stage = .working("Waiting for your permission to use AI…")
                    pendingAIConsent = { Task { await parseWithAI(text) } }
                    return
                }
                await parseWithAI(text)
                return
            }
            show(parsed)
        } catch StatementFileError.passwordRequired {
            stage = .password(source)
        } catch StatementFileError.wrongPassword {
            password = ""
            stage = .password(source)
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    @MainActor
    private func parseWithAI(_ text: String) async {
        do {
            stage = .working("Asking AI to find the transactions…")
            let parsed = try await AIService.parseStatement(
                text: text, currency: store.currency, configuration: store.aiConfiguration
            ) { done, total in
                if total > 1 { stage = .working("Asking AI to find the transactions… part \(min(done + 1, total)) of \(total)") }
            }
            show(parsed)
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    @MainActor
    private func show(_ parsed: [ParsedTransaction]) {
        guard !parsed.isEmpty else {
            stage = .failed("No transactions were found in this file.")
            return
        }
        drafts = parsed.map { p in
            DraftTransaction(
                parsed: p,
                include: !p.isCredit && !DuplicateDetector.isLikelyDuplicate(p, existing: store.expenses),
                isDuplicate: DuplicateDetector.isLikelyDuplicate(p, existing: store.expenses),
                paidBy: defaultPayer.isEmpty ? store.me : defaultPayer,
                accountID: defaultAccount,
                shares: store.household?.effectiveDefaultSplit ?? [:])
        }
        stage = .review
    }
}

struct DraftTransaction: Identifiable {
    var parsed: ParsedTransaction
    var include: Bool
    var isDuplicate: Bool
    var paidBy: MemberID
    var accountID: UUID?
    var shares: [MemberID: Double]
    var id: UUID { parsed.id }
}

struct ReviewTransactionsView: View {
    @Environment(LedgerStore.self) private var store
    @Binding var drafts: [DraftTransaction]
    var fileName: String
    var onDone: () -> Void
    @State private var editingIndex: Int?

    var body: some View {
        let selected = drafts.filter(\.include)
        List {
            Section {
                Text("\(drafts.count) transactions found. Tick the ones to save, and tap one to change its category, payer or split.")
                    .font(.subheadline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Menu {
                            Button("Household split") { applyToSelected(store.household?.effectiveDefaultSplit ?? [:]) }
                            Button("Personal (payer only)") { applyToSelected(nil) }
                        } label: {
                            Label("Split", systemImage: "chart.pie")
                        }
                        Menu {
                            ForEach(store.members) { m in
                                Button("\(m.emoji) \(store.name(m.id))") { applyPayer(m.id) }
                            }
                        } label: {
                            Label("Paid by", systemImage: "person")
                        }
                        Menu {
                            Button("Not set") { applyAccount(nil) }
                            ForEach(store.accounts) { a in
                                Button(a.displayName) { applyAccount(a.id) }
                            }
                        } label: {
                            Label("Card", systemImage: "creditcard")
                        }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
                .scrollClipDisabled()
                Text("These apply to the ticked lines.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach($drafts) { $draft in
                HStack(alignment: .top, spacing: 12) {
                    Button { draft.include.toggle() } label: {
                        Image(systemName: draft.include ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(draft.include ? Color.accentColor : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(draft.include ? "Included" : "Not included")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(draft.parsed.merchant).lineLimit(1)
                            Spacer()
                            Text(Money.format(draft.parsed.amount, draft.parsed.currency ?? store.currency))
                                .monospacedDigit()
                                .foregroundStyle(draft.parsed.isCredit ? Color.green : Color.primary)
                        }
                        Text(subtitle(draft))
                            .font(.caption).foregroundStyle(.secondary)
                        if draft.isDuplicate {
                            Label("Looks like an expense you already have", systemImage: "doc.on.doc")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                        if draft.parsed.isCredit {
                            Label("Payment or refund", systemImage: "arrow.uturn.backward")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editingIndex = drafts.firstIndex { $0.id == draft.id } }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                save()
            } label: {
                Text("Save \(selected.count) expense\(selected.count == 1 ? "" : "s") · \(Money.format(selected.reduce(0) { $0 + $1.parsed.amount }, store.currency))")
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true)
            .controlSize(.large)
            .padding()
            .disabled(selected.isEmpty)
        }
        .sheet(item: Binding(get: { editingIndex.map(IndexBox.init) }, set: { editingIndex = $0?.index })) { box in
            DraftEditor(draft: $drafts[box.index])
        }
    }

    private func subtitle(_ d: DraftTransaction) -> String {
        var parts = [
            d.parsed.date.formatted(date: .abbreviated, time: .omitted),
            ExpenseCategory.guess(d.parsed.category).title,
            "\(store.name(d.paidBy)) paid",
            SplitMath.label(d.shares, members: store.members),
        ]
        if d.accountID != nil { parts.append(store.accountName(d.accountID)) }
        return parts.joined(separator: " · ")
    }

    /// nil means "personal": the whole amount on each line's payer.
    private func applyToSelected(_ shares: [MemberID: Double]?) {
        let ids = store.members.map(\.id)
        for i in drafts.indices where drafts[i].include {
            drafts[i].shares = shares ?? SplitMath.solely(drafts[i].paidBy, among: ids)
        }
    }

    private func applyPayer(_ member: MemberID) {
        for i in drafts.indices where drafts[i].include { drafts[i].paidBy = member }
    }

    private func applyAccount(_ account: UUID?) {
        for i in drafts.indices where drafts[i].include { drafts[i].accountID = account }
    }

    private func save() {
        let items: [Expense] = drafts.filter(\.include).map { d in
            var e = store.newExpense(date: d.parsed.date)
            e.merchant = d.parsed.merchant
            e.amount = d.parsed.amount.rounded(2)
            e.currency = d.parsed.currency ?? store.currency
            e.category = ExpenseCategory.guess(d.parsed.category).rawValue
            e.paidBy = d.paidBy
            e.accountID = d.accountID
            e.shares = SplitMath.normalize(d.shares)
            e.source = .statement
            e.statementName = fileName
            return e
        }
        store.save(items)
        onDone()
    }
}

struct IndexBox: Identifiable {
    var index: Int
    var id: Int { index }
}

private struct DraftEditor: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var draft: DraftTransaction

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Include", isOn: $draft.include)
                    TextField("Merchant", text: $draft.parsed.merchant)
                    DatePicker("Date", selection: $draft.parsed.date, displayedComponents: .date)
                    CategoryPicker(category: $draft.parsed.category)
                }
                Section("Paid by") {
                    Picker("Paid by", selection: $draft.paidBy) {
                        ForEach(store.members) { m in Text("\(m.emoji) \(store.name(m.id))").tag(m.id) }
                    }
                    .pickerStyle(.segmented)
                    AccountPicker(selection: $draft.accountID)
                }
                Section("Split") {
                    SplitEditor(shares: $draft.shares, paidBy: draft.paidBy)
                }
            }
            .navigationTitle(Money.format(draft.parsed.amount, draft.parsed.currency ?? store.currency))
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
