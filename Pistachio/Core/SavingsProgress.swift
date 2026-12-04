import Foundation

/// How much a member (or the whole household) has saved towards a goal.
///
/// "Saved" means spending less than usual: for each finished month since the goal started,
/// the month's spend is compared with the average of the three months before it, and any
/// amount below that average counts as saved. Months that cost more than usual count as zero,
/// so one expensive month doesn't wipe out the progress already made.
enum SavingsProgress {
    /// A pistachio tres leches slice in Dubai, used for the playful "that's N slices" line.
    static let tresLechesPrice: Decimal = 30

    struct MonthResult: Equatable {
        var month: String
        var spent: Decimal
        /// nil when there is no earlier month to compare with.
        var usual: Decimal?
        var saved: Decimal {
            guard let usual, usual > spent else { return 0 }
            return (usual - spent).rounded(2)
        }
    }

    struct Progress: Equatable {
        var saved: Decimal
        var months: [MonthResult]
        /// This month so far, compared with the usual monthly spend.
        var current: MonthResult
        /// 0...1 when the goal has a target.
        func fraction(of target: Decimal?) -> Double? {
            guard let target, target > 0 else { return nil }
            return min(1, max(0, (saved / target).doubleValue))
        }
    }

    /// What `member` is responsible for in a month: their share of shared expenses plus their
    /// personal ones. With no member, the household total.
    static func spend(_ expenses: [Expense], member: MemberID?, month: String) -> Decimal {
        DashboardStats.live(expenses, month: month).reduce(0) { sum, e in
            sum + (member.map { e.shareAmount(for: $0) } ?? e.amount)
        }
    }

    /// Average spend over up to three earlier months that have any expenses.
    static func usual(_ expenses: [Expense], member: MemberID?, before month: String) -> Decimal? {
        let active = Set(expenses.filter { !$0.isDeleted }.map(\.monthKey))
        let earlier = (1...12).map { MonthKey.offset(month, by: -$0) }.filter { active.contains($0) }.prefix(3)
        guard !earlier.isEmpty else { return nil }
        let total = earlier.reduce(Decimal(0)) { $0 + spend(expenses, member: member, month: $1) }
        return (total / Decimal(earlier.count)).rounded(2)
    }

    static func result(_ expenses: [Expense], member: MemberID?, month: String) -> MonthResult {
        MonthResult(month: month, spent: spend(expenses, member: member, month: month),
                    usual: usual(expenses, member: member, before: month))
    }

    static func progress(for goal: SavingsGoal, expenses: [Expense], now month: String) -> Progress {
        var months: [MonthResult] = []
        var m = goal.startMonth
        var guardCount = 0
        while m < month && guardCount < 240 {
            months.append(result(expenses, member: goal.owner, month: m))
            m = MonthKey.offset(m, by: 1)
            guardCount += 1
        }
        let saved = months.reduce(Decimal(0)) { $0 + $1.saved }
        return Progress(saved: saved, months: months, current: result(expenses, member: goal.owner, month: month))
    }

    /// Whole pistachio tres leches slices an amount buys.
    static func slices(_ amount: Decimal) -> Int {
        guard amount > 0 else { return 0 }
        return Int((amount / tresLechesPrice).doubleValue.rounded(.down))
    }
}
