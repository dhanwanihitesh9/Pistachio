import Foundation
@testable import PistachioCore

enum Fixture {
    static let a = "member-a"
    static let b = "member-b"
    static let householdID = "HH-TEST01"
    static let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    static func household(updatedAt: Date = t0) -> Household {
        Household(
            id: householdID, name: "Home", currency: "AED", region: "UAE",
            members: [
                Member(id: a, name: "Hitesh", emoji: "🙂", joinedAt: t0, updatedAt: t0),
                Member(id: b, name: "Partner", emoji: "🌸", joinedAt: t0.addingTimeInterval(60), updatedAt: t0),
            ],
            defaultSplit: [a: 50, b: 50], updatedAt: updatedAt, updatedBy: a)
    }

    static func expense(
        _ amount: Decimal, paidBy: MemberID = a, shares: [MemberID: Double] = [a: 50, b: 50],
        date: Date = t0, updatedAt: Date = t0, by: MemberID = a, merchant: String = "Carrefour",
        id: UUID = UUID(), deleted: Bool = false
    ) -> Expense {
        Expense(
            id: id, householdID: householdID, date: date, merchant: merchant, note: "", amount: amount,
            currency: "AED", category: ExpenseCategory.groceries.rawValue, paidBy: paidBy, shares: shares,
            source: .manual, statementName: nil, createdBy: by, createdAt: t0, updatedAt: updatedAt,
            updatedBy: by, isDeleted: deleted)
    }

    static func settlement(
        from: MemberID, to: MemberID, amount: Decimal, month: String, confirmedBy: [MemberID],
        id: UUID = UUID(), updatedAt: Date = t0, by: MemberID = a
    ) -> Settlement {
        Settlement(
            id: id, householdID: householdID, monthKey: month, from: from, to: to, amount: amount,
            method: "Cash", note: "", createdBy: by, createdAt: t0,
            confirmations: Dictionary(uniqueKeysWithValues: confirmedBy.map { ($0, t0) }),
            updatedAt: updatedAt, updatedBy: by, isDeleted: false)
    }

    static func bundle(_ snapshot: LedgerSnapshot, from sender: MemberID = b) -> SyncBundle {
        SyncBundle(householdID: snapshot.household.id, senderMemberID: sender, senderName: "Partner",
                   sentAt: t0, snapshot: snapshot)
    }
}
