import Foundation

struct MemberMonthTotals: Equatable {
    var paid: Decimal = 0
    /// The member's share of all expenses in the month.
    var share: Decimal = 0
    var settledOut: Decimal = 0
    var settledIn: Decimal = 0
    /// Positive: others owe this member. Negative: this member owes others.
    var net: Decimal { paid - share + settledOut - settledIn }
}

struct Transfer: Equatable, Hashable, Identifiable {
    var from: MemberID
    var to: MemberID
    var amount: Decimal
    var id: String { "\(from)->\(to)" }
}

struct MonthBalance {
    var monthKey: String
    var total: Decimal
    var expenseCount: Int
    var members: [MemberID: MemberMonthTotals]
    /// Minimal set of payments that would clear the month, after confirmed settlements.
    var transfers: [Transfer]
    var confirmed: [Settlement]
    var pending: [Settlement]

    var isSettled: Bool { expenseCount > 0 && transfers.isEmpty && pending.isEmpty }

    func net(for member: MemberID) -> Decimal { members[member]?.net ?? 0 }

    /// How much `member` owes to each other member (only the transfers they make).
    func owes(_ member: MemberID) -> [Transfer] { transfers.filter { $0.from == member } }
    func owed(_ member: MemberID) -> [Transfer] { transfers.filter { $0.to == member } }
}

enum BalanceCalculator {
    static let tolerance: Decimal = 0.01

    static func month(
        _ monthKey: String,
        expenses: [Expense],
        settlements: [Settlement],
        members: [Member]
    ) -> MonthBalance {
        let monthExpenses = expenses.filter { !$0.isDeleted && $0.monthKey == monthKey }
        let monthSettlements = settlements.filter { !$0.isDeleted && $0.monthKey == monthKey }

        var totals = Dictionary(uniqueKeysWithValues: members.map { ($0.id, MemberMonthTotals()) })
        var total: Decimal = 0
        for e in monthExpenses {
            total += e.amount
            totals[e.paidBy, default: MemberMonthTotals()].paid += e.amount
            for (member, _) in e.shares {
                totals[member, default: MemberMonthTotals()].share += e.shareAmount(for: member)
            }
        }
        let confirmed = monthSettlements.filter(\.isConfirmed)
        for s in confirmed {
            totals[s.from, default: MemberMonthTotals()].settledOut += s.amount
            totals[s.to, default: MemberMonthTotals()].settledIn += s.amount
        }
        let transfers = simplify(totals.mapValues(\.net))
        return MonthBalance(
            monthKey: monthKey,
            total: total,
            expenseCount: monthExpenses.count,
            members: totals,
            transfers: transfers,
            confirmed: confirmed.sorted { $0.createdAt < $1.createdAt },
            pending: monthSettlements.filter { !$0.isConfirmed }.sorted { $0.createdAt < $1.createdAt }
        )
    }

    /// Greedy debt simplification: largest debtor pays largest creditor until everyone is square.
    /// For two people this is just "A pays B the difference".
    static func simplify(_ nets: [MemberID: Decimal]) -> [Transfer] {
        var creditors = nets.filter { $0.value > tolerance }.map { ($0.key, $0.value) }
        var debtors = nets.filter { $0.value < -tolerance }.map { ($0.key, -$0.value) }
        creditors.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        debtors.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }

        var result: [Transfer] = []
        var i = 0, j = 0
        while i < debtors.count && j < creditors.count {
            let amount = min(debtors[i].1, creditors[j].1)
            let rounded = amount.rounded(2)
            if rounded > tolerance {
                result.append(Transfer(from: debtors[i].0, to: creditors[j].0, amount: rounded))
            }
            debtors[i].1 -= amount
            creditors[j].1 -= amount
            if debtors[i].1 <= tolerance { i += 1 }
            if creditors[j].1 <= tolerance { j += 1 }
        }
        return result
    }

    /// Months that have any activity, newest first.
    static func activeMonths(expenses: [Expense], settlements: [Settlement]) -> [String] {
        let keys = Set(expenses.filter { !$0.isDeleted }.map(\.monthKey))
            .union(settlements.filter { !$0.isDeleted }.map(\.monthKey))
        return keys.sorted(by: >)
    }
}
