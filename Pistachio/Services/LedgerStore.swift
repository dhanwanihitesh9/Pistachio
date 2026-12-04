import Foundation
import Observation

/// The phone's own identity inside a household. Stored outside the ledger because it
/// never syncs: each phone has exactly one "me".
struct DeviceProfile: Codable, Equatable {
    var memberID: MemberID
    var name: String
    var emoji: String
}

/// Single source of truth for the UI. Holds the ledger in memory and writes it to
/// `Application Support/ledger.json` after every change.
@MainActor
@Observable
final class LedgerStore {
    private(set) var snapshot: LedgerSnapshot?
    private(set) var profile: DeviceProfile?
    private(set) var lastSync: [MemberID: Date] = [:]
    var aiConfiguration: AIConfiguration { didSet { saveAIConfiguration() } }
    var lastError: String?

    private let fileURL: URL
    private let defaults: UserDefaults

    init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("ledger.json")
        self.defaults = defaults
        aiConfiguration = (defaults.data(forKey: Keys.ai)).flatMap { try? JSONDecoder().decode(AIConfiguration.self, from: $0) }
            ?? AIConfiguration()
        profile = defaults.data(forKey: Keys.profile).flatMap { try? JSONDecoder().decode(DeviceProfile.self, from: $0) }
        lastSync = (defaults.dictionary(forKey: Keys.lastSync) as? [String: Date]) ?? [:]
        load()
    }

    private enum Keys {
        static let ai = "aiConfiguration"
        static let profile = "deviceProfile"
        static let lastSync = "lastSyncByMember"
    }

    // MARK: Derived

    var household: Household? { snapshot?.household }
    var me: MemberID { profile?.memberID ?? "" }
    var members: [Member] { snapshot?.household.members ?? [] }
    var currency: String { snapshot?.household.currency ?? "AED" }
    var expenses: [Expense] { snapshot?.expenses.filter { !$0.isDeleted } ?? [] }
    var settlements: [Settlement] { snapshot?.settlements.filter { !$0.isDeleted } ?? [] }
    var budgets: [Budget] { snapshot?.budgets.filter { !$0.isDeleted } ?? [] }
    var accounts: [PaymentAccount] {
        (snapshot?.accounts.filter { !$0.isDeleted } ?? []).sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func account(_ id: UUID?) -> PaymentAccount? {
        guard let id else { return nil }
        return snapshot?.accounts.first { $0.id == id }
    }

    func accountName(_ id: UUID?) -> String {
        guard let id else { return "No card set" }
        return account(id)?.displayName ?? "Removed card"
    }

    /// Stable colour slot for charts.
    func accountIndex(_ id: UUID?) -> Int {
        guard let id else { return 7 }
        return accounts.firstIndex { $0.id == id } ?? 7
    }
    var insights: [InsightReport] {
        (snapshot?.insights.filter { !$0.isDeleted } ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    func expenses(in month: String) -> [Expense] {
        expenses.filter { $0.monthKey == month }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.createdAt > $1.createdAt }
    }

    func balance(for month: String) -> MonthBalance {
        BalanceCalculator.month(month, expenses: snapshot?.expenses ?? [], settlements: snapshot?.settlements ?? [], members: members)
    }

    func name(_ id: MemberID) -> String {
        id == me ? "You" : (household?.name(of: id) ?? "Unknown")
    }

    /// The name for the object of a sentence: "Sara owes you", not "Sara owes You".
    func objectName(_ id: MemberID) -> String {
        id == me ? "you" : name(id)
    }

    // MARK: Setup

    func createHousehold(name: String, currency: String, region: String, myName: String, emoji: String) {
        let now = Date()
        let me = DeviceProfile(memberID: UUID().uuidString, name: myName, emoji: emoji)
        let member = Member(id: me.memberID, name: myName, emoji: emoji, joinedAt: now, updatedAt: now)
        let household = Household(
            id: Household.makeID(), name: name, currency: currency, region: region,
            members: [member], defaultSplit: [member.id: 100], updatedAt: now, updatedBy: member.id)
        setProfile(me)
        snapshot = LedgerSnapshot(household: household)
        save()
    }

    /// Joining needs no network: the phone creates a placeholder household with the shared
    /// id. Its settings carry the oldest possible stamp, so the first sync with an existing
    /// member adopts their name, currency and split.
    func joinHousehold(id: String, myName: String, emoji: String) {
        let now = Date()
        let me = DeviceProfile(memberID: UUID().uuidString, name: myName, emoji: emoji)
        let member = Member(id: me.memberID, name: myName, emoji: emoji, joinedAt: now, updatedAt: now)
        let household = Household(
            id: Household.normalizeID(id), name: "My household", currency: "AED", region: "UAE",
            members: [member], defaultSplit: [:], updatedAt: .distantPast, updatedBy: "")
        setProfile(me)
        snapshot = LedgerSnapshot(household: household)
        save()
    }

    func updateProfile(name: String, emoji: String) {
        guard var profile, var snap = snapshot,
              let i = snap.household.members.firstIndex(where: { $0.id == profile.memberID }) else { return }
        profile.name = name
        profile.emoji = emoji
        setProfile(profile)
        snap.household.members[i].name = name
        snap.household.members[i].emoji = emoji
        snap.household.members[i].updatedAt = Date()
        commit(snap)
    }

    func updateHousehold(_ change: (inout Household) -> Void) {
        guard var snap = snapshot else { return }
        change(&snap.household)
        snap.household.updatedAt = Date()
        snap.household.updatedBy = me
        commit(snap)
    }

    // MARK: Expenses

    func newExpense(date: Date = Date()) -> Expense {
        let now = Date()
        return Expense(
            id: UUID(), householdID: household?.id ?? "", date: date, merchant: "", note: "", amount: 0,
            currency: currency, category: ExpenseCategory.other.rawValue, paidBy: me,
            shares: household?.effectiveDefaultSplit ?? [:], source: .manual, statementName: nil,
            createdBy: me, createdAt: now, updatedAt: now, updatedBy: me, isDeleted: false)
    }

    func save(_ expense: Expense) { save([expense]) }

    func save(_ items: [Expense]) {
        guard var snap = snapshot else { return }
        let now = Date()
        for var e in items {
            e.updatedAt = now
            e.updatedBy = me
            if let i = snap.expenses.firstIndex(where: { $0.id == e.id }) {
                snap.expenses[i] = e
            } else {
                snap.expenses.append(e)
            }
        }
        commit(snap)
        BudgetAlerts.check(store: self)
    }

    func delete(_ expense: Expense) {
        var e = expense
        e.isDeleted = true
        save(e)
    }

    // MARK: Settlements

    func proposeSettlement(_ transfer: Transfer, month: String, method: String, note: String) {
        guard var snap = snapshot else { return }
        let now = Date()
        var confirmations: [MemberID: Date] = [:]
        if transfer.from == me || transfer.to == me { confirmations[me] = now }
        snap.settlements.append(Settlement(
            id: UUID(), householdID: snap.household.id, monthKey: month, from: transfer.from, to: transfer.to,
            amount: transfer.amount, method: method, note: note, createdBy: me, createdAt: now,
            confirmations: confirmations, updatedAt: now, updatedBy: me, isDeleted: false))
        commit(snap)
    }

    func confirm(_ settlement: Settlement) {
        mutateSettlement(settlement.id) { $0.confirmations[me] = Date() }
    }

    func withdraw(_ settlement: Settlement) {
        mutateSettlement(settlement.id) { $0.isDeleted = true }
    }

    private func mutateSettlement(_ id: UUID, _ change: (inout Settlement) -> Void) {
        guard var snap = snapshot, let i = snap.settlements.firstIndex(where: { $0.id == id }) else { return }
        change(&snap.settlements[i])
        snap.settlements[i].updatedAt = Date()
        snap.settlements[i].updatedBy = me
        commit(snap)
    }

    // MARK: Budgets

    func setBudget(category: ExpenseCategory, limit: Decimal?) {
        guard var snap = snapshot else { return }
        let now = Date()
        if let i = snap.budgets.firstIndex(where: { $0.category == category.rawValue && !$0.isDeleted }) {
            if let limit, limit > 0 { snap.budgets[i].monthlyLimit = limit } else { snap.budgets[i].isDeleted = true }
            snap.budgets[i].updatedAt = now
            snap.budgets[i].updatedBy = me
        } else if let limit, limit > 0 {
            BudgetAlerts.requestPermission()
            snap.budgets.append(Budget(
                id: UUID(), householdID: snap.household.id, category: category.rawValue, monthlyLimit: limit,
                updatedAt: now, updatedBy: me, isDeleted: false))
        }
        commit(snap)
    }

    // MARK: Cards and accounts

    func save(_ account: PaymentAccount) {
        guard var snap = snapshot else { return }
        var a = account
        a.updatedAt = Date()
        a.updatedBy = me
        if let i = snap.accounts.firstIndex(where: { $0.id == a.id }) {
            snap.accounts[i] = a
        } else {
            snap.accounts.append(a)
        }
        commit(snap)
    }

    func newAccount() -> PaymentAccount {
        PaymentAccount(id: UUID(), householdID: household?.id ?? "", name: "", kind: .creditCard, last4: "",
                       owner: me, updatedAt: Date(), updatedBy: me, isDeleted: false)
    }

    /// Expenses keep their card id, so the report shows "Removed card" instead of losing it.
    func delete(_ account: PaymentAccount) {
        var a = account
        a.isDeleted = true
        save(a)
    }

    // MARK: Savings goals

    var goals: [SavingsGoal] {
        (snapshot?.goals.filter { !$0.isDeleted } ?? []).sorted { ($0.owner == me ? 0 : 1, $0.title) < ($1.owner == me ? 0 : 1, $1.title) }
    }

    /// My own goal, or else a shared one. Shown on Home.
    var myGoal: SavingsGoal? {
        goals.first { $0.owner == me } ?? goals.first { $0.owner == nil }
    }

    func newGoal(title: String = "", emoji: String = "🎯") -> SavingsGoal {
        SavingsGoal(id: UUID(), householdID: household?.id ?? "", owner: me, title: title, emoji: emoji,
                    target: nil, startMonth: MonthKey.from(Date()), updatedAt: Date(), updatedBy: me, isDeleted: false)
    }

    func save(_ goal: SavingsGoal) {
        guard var snap = snapshot else { return }
        var g = goal
        g.householdID = snap.household.id
        g.updatedAt = Date()
        g.updatedBy = me
        if let i = snap.goals.firstIndex(where: { $0.id == g.id }) {
            snap.goals[i] = g
        } else {
            snap.goals.append(g)
        }
        commit(snap)
    }

    func delete(_ goal: SavingsGoal) {
        var g = goal
        g.isDeleted = true
        save(g)
    }

    // MARK: Insights

    func add(_ report: InsightReport) {
        guard var snap = snapshot else { return }
        snap.insights.append(report)
        commit(snap)
    }

    func delete(_ report: InsightReport) {
        guard var snap = snapshot, let i = snap.insights.firstIndex(where: { $0.id == report.id }) else { return }
        snap.insights[i].isDeleted = true
        snap.insights[i].updatedAt = Date()
        snap.insights[i].updatedBy = me
        commit(snap)
    }

    // MARK: Sync

    func makeBundle() -> SyncBundle? {
        guard let snapshot, let profile else { return nil }
        return SyncBundle(
            householdID: snapshot.household.id, senderMemberID: profile.memberID, senderName: profile.name,
            sentAt: Date(), snapshot: snapshot)
    }

    func preview(_ bundle: SyncBundle) throws -> SyncPreview {
        guard let snapshot else { throw SyncError.unreadable }
        return try SyncEngine.preview(local: snapshot, incoming: bundle)
    }

    /// Applies an accepted preview. Re-merges against the current ledger in case it changed
    /// while the preview sheet was open.
    func accept(_ preview: SyncPreview) throws {
        let fresh = try self.preview(preview.bundle)
        commit(fresh.merged)
        BudgetAlerts.check(store: self)
        lastSync[preview.bundle.senderMemberID] = Date()
        defaults.set(lastSync, forKey: Keys.lastSync)
    }

    // MARK: Export

    func csvExport() -> String {
        var lines = ["Date,Merchant,Category,Card,Amount,Currency,Paid by,Split,Note"]
        let f = StatementDates.iso
        for e in expenses.sorted(by: { $0.date < $1.date }) {
            let split = members.map { "\($0.name) \(String(format: "%.0f", e.shares[$0.id] ?? 0))%" }.joined(separator: " ")
            let fields = [f.string(from: e.date), e.merchant, e.categoryValue.title, accountName(e.accountID), "\(e.amount)", e.currency,
                          household?.name(of: e.paidBy) ?? "", split, e.note]
            lines.append(fields.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    func resetEverything() {
        snapshot = nil
        profile = nil
        try? FileManager.default.removeItem(at: fileURL)
        defaults.removeObject(forKey: Keys.profile)
        defaults.removeObject(forKey: Keys.lastSync)
        lastSync = [:]
    }

    // MARK: Persistence

    private func commit(_ snap: LedgerSnapshot) {
        snapshot = snap
        save()
    }

    private func setProfile(_ p: DeviceProfile) {
        profile = p
        defaults.set(try? JSONEncoder().encode(p), forKey: Keys.profile)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            snapshot = try JSONDecoder().decode(LedgerSnapshot.self, from: data)
        } catch {
            lastError = "Couldn't read saved data: \(error.localizedDescription)"
        }
    }

    private func save() {
        guard let snapshot else { return }
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            lastError = "Couldn't save: \(error.localizedDescription)"
        }
    }

    private func saveAIConfiguration() {
        defaults.set(try? JSONEncoder().encode(aiConfiguration), forKey: Keys.ai)
    }
}
