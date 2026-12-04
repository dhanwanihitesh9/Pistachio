import Foundation

/// Numbers behind the Home dashboard, the Activity filters and the monthly report.
/// Everything is grouped by the transaction's own date, never by when it was imported.
enum DashboardStats {
    struct MerchantStat: Identifiable, Equatable {
        var merchant: String
        var total: Decimal
        var count: Int
        var id: String { merchant.lowercased() }
        var average: Decimal { count > 0 ? (total / Decimal(count)).rounded(2) : 0 }
    }

    struct AccountStat: Identifiable, Equatable {
        /// nil means "No card set".
        var accountID: UUID?
        var total: Decimal
        var count: Int
        var id: String { accountID?.uuidString ?? "none" }
    }

    struct MonthChange: Equatable {
        var current: Decimal
        var previous: Decimal
        /// nil when last month had no spending to compare with.
        var percent: Double? {
            guard previous > 0 else { return nil }
            return ((current - previous) / previous).doubleValue
        }
    }

    static func live(_ expenses: [Expense], month: String) -> [Expense] {
        expenses.filter { !$0.isDeleted && $0.monthKey == month }
    }

    static func total(_ expenses: [Expense], month: String) -> Decimal {
        live(expenses, month: month).reduce(0) { $0 + $1.amount }
    }

    static func change(_ expenses: [Expense], month: String) -> MonthChange {
        MonthChange(current: total(expenses, month: month),
                    previous: total(expenses, month: MonthKey.offset(month, by: -1)))
    }

    static func topCategory(_ expenses: [Expense], month: String) -> (ExpenseCategory, Decimal)? {
        LocalInsights.categoryTotals(expenses, month: month).max { $0.value < $1.value }.map { ($0.key, $0.value) }
    }

    static func merchants(_ expenses: [Expense], month: String) -> [MerchantStat] {
        var byKey: [String: MerchantStat] = [:]
        for e in live(expenses, month: month) {
            let name = e.merchant.trimmingCharacters(in: .whitespaces)
            let key = name.lowercased()
            var stat = byKey[key] ?? MerchantStat(merchant: name.isEmpty ? "Unknown" : name, total: 0, count: 0)
            stat.total += e.amount
            stat.count += 1
            byKey[key] = stat
        }
        return byKey.values.sorted { $0.total != $1.total ? $0.total > $1.total : $0.merchant < $1.merchant }
    }

    static func topMerchants(_ expenses: [Expense], month: String, limit: Int = 5) -> [MerchantStat] {
        Array(merchants(expenses, month: month).prefix(limit))
    }

    /// Merchants charged two or more times this month.
    static func recurringThisMonth(_ expenses: [Expense], month: String) -> [MerchantStat] {
        merchants(expenses, month: month).filter { $0.count >= 2 }
    }

    static func byAccount(_ expenses: [Expense], month: String) -> [AccountStat] {
        var totals: [UUID?: AccountStat] = [:]
        for e in live(expenses, month: month) {
            var stat = totals[e.accountID] ?? AccountStat(accountID: e.accountID, total: 0, count: 0)
            stat.total += e.amount
            stat.count += 1
            totals[e.accountID] = stat
        }
        return totals.values.sorted { $0.total > $1.total }
    }

    /// The month to open the dashboard on: this month if it has data, else the latest that does.
    static func defaultMonth(_ expenses: [Expense], now: Date = Date()) -> String {
        let current = MonthKey.from(now)
        let months = Set(expenses.filter { !$0.isDeleted }.map(\.monthKey))
        if months.contains(current) || months.isEmpty { return current }
        return months.filter { $0 <= current }.max() ?? current
    }
}

/// Filters for the Activity list and search, with the filtered total shown in the footer.
struct ExpenseFilter: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case all = "All", shared = "Shared", personal = "Personal"
        var id: String { rawValue }
    }

    var text = ""
    var kind: Kind = .all
    var category: ExpenseCategory?
    /// `.some(nil)` filters for expenses with no card set.
    var account: UUID??
    var paidBy: MemberID?

    var isActive: Bool { !text.isEmpty || kind != .all || category != nil || account != nil || paidBy != nil }

    func matches(_ e: Expense) -> Bool {
        if e.isDeleted { return false }
        switch kind {
        case .all: break
        case .shared: if !e.isShared { return false }
        case .personal: if e.isShared { return false }
        }
        if let category, e.categoryValue != category { return false }
        if let account, e.accountID != account { return false }
        if let paidBy, e.paidBy != paidBy { return false }
        let q = text.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let hit = e.merchant.localizedCaseInsensitiveContains(q) || e.note.localizedCaseInsensitiveContains(q)
                || e.categoryValue.title.localizedCaseInsensitiveContains(q) || "\(e.amount)".contains(q)
            if !hit { return false }
        }
        return true
    }

    static func total(_ items: [Expense]) -> Decimal { items.reduce(0) { $0 + $1.amount } }
}

/// Suggests a monthly budget per category from the average of recent full months.
enum BudgetSuggester {
    /// Averages the `months` months before `month` that have any spending, rounded up to the nearest 50.
    static func suggest(_ expenses: [Expense], before month: String, months: Int = 6) -> [ExpenseCategory: Decimal] {
        let keys = (1...months).map { MonthKey.offset(month, by: -$0) }
        let activeMonths = keys.filter { key in expenses.contains { !$0.isDeleted && $0.monthKey == key } }
        guard !activeMonths.isEmpty else { return [:] }
        var sums: [ExpenseCategory: Decimal] = [:]
        for key in activeMonths {
            for (category, amount) in LocalInsights.categoryTotals(expenses, month: key) {
                sums[category, default: 0] += amount
            }
        }
        return sums.mapValues { sum in
            let average = (sum / Decimal(activeMonths.count)).doubleValue
            return Decimal((average / 50).rounded(.up) * 50)
        }
    }

    enum Level: Equatable { case fine, warning, over }

    /// 80% of the limit is a warning, 100% is over.
    static func level(spent: Decimal, limit: Decimal) -> Level {
        guard limit > 0 else { return .fine }
        if spent >= limit { return .over }
        if spent >= limit * Decimal(0.8) { return .warning }
        return .fine
    }
}

extension BalanceCalculator {
    /// Each member's running net across every month, counting confirmed settlements.
    static func allTime(expenses: [Expense], settlements: [Settlement], members: [Member]) -> [MemberID: Decimal] {
        var nets = Dictionary(uniqueKeysWithValues: members.map { ($0.id, Decimal(0)) })
        for e in expenses where !e.isDeleted {
            nets[e.paidBy, default: 0] += e.amount
            for member in e.shares.keys { nets[member, default: 0] -= e.shareAmount(for: member) }
        }
        for s in settlements where !s.isDeleted && s.isConfirmed {
            nets[s.from, default: 0] += s.amount
            nets[s.to, default: 0] -= s.amount
        }
        return nets
    }
}
