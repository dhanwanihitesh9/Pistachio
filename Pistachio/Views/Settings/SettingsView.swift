import SwiftUI

struct SettingsView: View {
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showSync = false
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                Section("You") {
                    NavigationLink { ProfileEditor() } label: {
                        HStack {
                            MemberBadge(member: store.household?.member(store.me))
                            Text(store.profile?.name ?? "")
                        }
                    }
                }

                Section("Household") {
                    NavigationLink("Household and members") { HouseholdSettingsView() }
                    NavigationLink { AccountsView() } label: {
                        LabeledContent("Cards and accounts", value: "\(store.accounts.count)")
                    }
                    NavigationLink("Monthly budgets") { BudgetsView() }
                    NavigationLink { GoalsView() } label: {
                        LabeledContent("Savings goals", value: store.myGoal.map { "\($0.emoji) \($0.title)" } ?? "None")
                    }
                    Button("Sync with members") { showSync = true }
                }

                Section("AI") {
                    NavigationLink { AIConfigView() } label: {
                        LabeledContent("AI configuration", value: store.aiConfiguration.model)
                    }
                }

                Section {
                    ShareFileButton(title: "Export expenses as CSV", systemImage: "tablecells") {
                        try SyncFile.writeText(store.csvExport(), name: "expenses-\(store.household?.id ?? "export").csv")
                    }
                    ShareFileButton(title: "Back up everything", systemImage: "externaldrive") {
                        guard let bundle = store.makeBundle() else { throw SyncError.unreadable }
                        return try SyncFile.write(bundle)
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("A backup is a sync file. Open it on a new phone after joining the same household to restore everything.")
                }

                Section("About") {
                    Link(destination: URL(string: "https://hiteshdhanwani.com/pistachio/privacy")!) {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                    Link(destination: URL(string: "https://hiteshdhanwani.com/pistachio/app")!) {
                        Label("Help and support", systemImage: "questionmark.circle")
                    }
                    LabeledContent("Version", value: Self.appVersion)
                }

                Section {
                    Button("Leave household and erase this phone", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("Pistachio keeps everything on your phones. There's no account and no server. Made by someone who saves for pistachio tres leches. 🍰")
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showSync) { SyncView() }
            .confirmationDialog("Erase all data on this phone?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Erase", role: .destructive) {
                    dismiss()
                    store.resetEverything()
                }
            } message: {
                Text("Other members keep their copy. Sync with them first if you have changes they don't have.")
            }
        }
    }
}

private struct ProfileEditor: View {
    @Environment(LedgerStore.self) private var store
    @State private var name = ""
    @State private var emoji = ""

    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("Emoji", text: $emoji)
        }
        .navigationTitle("Your profile")
        .onAppear {
            name = store.profile?.name ?? ""
            emoji = store.profile?.emoji ?? "🙂"
        }
        .onDisappear {
            let n = name.trimmingCharacters(in: .whitespaces)
            if !n.isEmpty, n != store.profile?.name || emoji != store.profile?.emoji {
                store.updateProfile(name: n, emoji: String(emoji.prefix(2)))
            }
        }
    }
}

struct HouseholdSettingsView: View {
    @Environment(LedgerStore.self) private var store
    @State private var name = ""
    @State private var currency = "AED"
    @State private var region = ""
    @State private var split: [MemberID: Double] = [:]
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Household ID") {
                    Text(store.household?.id ?? "").font(.body.monospaced()).textSelection(.enabled)
                }
                if let id = store.household?.id {
                    ShareLink(item: "Join my household in Pistachio with this ID: \(id)") {
                        Label("Share household ID", systemImage: "person.badge.plus")
                    }
                }
            } footer: {
                Text("New members choose Join household and type this ID, then sync with you once.")
            }

            Section("Details") {
                LabeledContent("Name") {
                    TextField("Household name", text: $name).multilineTextAlignment(.trailing)
                }
                Picker("Currency", selection: $currency) {
                    ForEach(OnboardingView.currencies, id: \.self) { Text($0) }
                }
                LabeledContent("Region") {
                    TextField("Country, for AI tips", text: $region).multilineTextAlignment(.trailing)
                }
            }

            Section("Members") {
                ForEach(store.members) { m in
                    HStack {
                        MemberBadge(member: m)
                        Text(store.name(m.id))
                        Spacer()
                        Text("joined \(m.joinedAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                SplitEditor(shares: $split, paidBy: store.me)
            } header: {
                Text("Default split for shared expenses")
            } footer: {
                Text("Used for every new shared expense. You can still change the split on each transaction.")
            }

            Section {
                Button("Save household settings") { save() }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !SplitMath.isValid(split))
            }
        }
        .navigationTitle("Household")
        .onAppear {
            guard !loaded, let h = store.household else { return }
            name = h.name
            currency = h.currency
            region = h.region
            split = h.effectiveDefaultSplit
            loaded = true
        }
    }

    private func save() {
        let normalized = SplitMath.normalize(split)
        store.updateHousehold { h in
            h.name = name.trimmingCharacters(in: .whitespaces)
            h.currency = currency
            h.region = region
            h.defaultSplit = normalized
        }
    }
}

struct BudgetsView: View {
    @Environment(LedgerStore.self) private var store
    @State private var drafts: [String: String] = [:]
    @State private var suggestions: [ExpenseCategory: Decimal] = [:]

    var body: some View {
        Form {
            if !suggestions.isEmpty {
                Section {
                    Button {
                        for (c, value) in suggestions where (drafts[c.rawValue] ?? "").isEmpty {
                            drafts[c.rawValue] = "\(value)"
                        }
                    } label: {
                        Label("Fill empty budgets from the last 6 months", systemImage: "wand.and.stars")
                    }
                } footer: {
                    Text("Uses your average monthly spend per category over the last 6 months with data, rounded up to the nearest 50.")
                }
            }
            Section {
                ForEach(ExpenseCategory.allCases) { c in
                    HStack {
                        CategoryIcon(category: c, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.title).lineLimit(1)
                            if let s = suggestions[c] {
                                Text("Suggested \(Money.short(s, store.currency))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        TextField("No limit", text: binding(c))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 110)
                            .onSubmit { commit(c) }
                    }
                }
            } footer: {
                Text("Monthly household limits in \(store.currency). You get a notification at 80% and 100%, they show on Home, and they're shared with members when you sync.")
            }
        }
        .navigationTitle("Budgets")
        .onAppear {
            for b in store.budgets { drafts[b.category] = "\(b.monthlyLimit)" }
            suggestions = BudgetSuggester.suggest(store.expenses, before: MonthKey.from(Date()))
        }
        .onDisappear {
            for c in ExpenseCategory.allCases { commit(c) }
        }
    }

    private func binding(_ c: ExpenseCategory) -> Binding<String> {
        Binding(get: { drafts[c.rawValue] ?? "" }, set: { drafts[c.rawValue] = $0 })
    }

    private func commit(_ c: ExpenseCategory) {
        let text = drafts[c.rawValue] ?? ""
        let value = StatementNumbers.parse(text)
        let existing = store.budgets.first { $0.category == c.rawValue }?.monthlyLimit
        guard value != existing else { return }
        if value == nil && existing == nil { return }
        store.setBudget(category: c, limit: value)
    }
}

/// The household's cards and accounts. Synced, so both partners pick from the same list.
struct AccountsView: View {
    @Environment(LedgerStore.self) private var store
    @State private var editing: PaymentAccount?

    var body: some View {
        List {
            Section {
                ForEach(store.accounts) { a in
                    Button { editing = a } label: {
                        HStack(spacing: 12) {
                            Image(systemName: a.kind.symbol)
                                .foregroundStyle(Color.account(store.accountIndex(a.id)))
                                .frame(width: 36, height: 36)
                                .background(Color.account(store.accountIndex(a.id)).opacity(0.15), in: .rect(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.displayName)
                                Text("\(a.kind.title)\(a.owner.map { " · " + store.name($0) } ?? "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { store.delete(a) }
                    }
                }
                Button {
                    editing = store.newAccount()
                } label: {
                    Label("Add card or account", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("Pick a card on each expense, or once for a whole statement, to see spending per card on Home and in the monthly report.")
            }
            if store.accounts.isEmpty {
                Section("Quick add") {
                    ForEach(["Emirates NBD card", "ADCB card", "FAB card", "Mashreq card", "RAKBANK card", "Cash"], id: \.self) { name in
                        Button(name) {
                            var a = store.newAccount()
                            a.name = name
                            a.kind = name == "Cash" ? .cash : .creditCard
                            store.save(a)
                        }
                    }
                }
            }
        }
        .navigationTitle("Cards and accounts")
        .sheet(item: $editing) { a in AccountEditor(account: a) }
    }
}

private struct AccountEditor: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var account: PaymentAccount

    init(account: PaymentAccount) {
        _account = State(initialValue: account)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name, e.g. ENBD Visa", text: $account.name)
                Picker("Type", selection: $account.kind) {
                    ForEach(AccountKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                TextField("Last 4 digits (optional)", text: $account.last4)
                    .keyboardType(.numberPad)
                    .onChange(of: account.last4) { account.last4 = String(account.last4.filter(\.isNumber).prefix(4)) }
                Picker("Belongs to", selection: $account.owner) {
                    Text("Shared").tag(MemberID?.none)
                    ForEach(store.members) { m in Text("\(m.emoji) \(store.name(m.id))").tag(MemberID?.some(m.id)) }
                }
            }
            .navigationTitle(account.name.isEmpty ? "New card" : account.name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        account.name = account.name.trimmingCharacters(in: .whitespaces)
                        store.save(account)
                        dismiss()
                    }
                    .disabled(account.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
