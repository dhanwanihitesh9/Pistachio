import XCTest
@testable import PistachioCore

final class BalanceTests: XCTestCase {
    private let month = MonthKey.from(Fixture.t0)

    func testEqualSplitOwes() {
        let expenses = [
            Fixture.expense(300, paidBy: Fixture.a),            // B owes A 150
            Fixture.expense(100, paidBy: Fixture.b),            // A owes B 50
        ]
        let balance = BalanceCalculator.month(month, expenses: expenses, settlements: [], members: Fixture.household().members)

        XCTAssertEqual(balance.total, 400)
        XCTAssertEqual(balance.net(for: Fixture.a), 100)
        XCTAssertEqual(balance.transfers, [Transfer(from: Fixture.b, to: Fixture.a, amount: 100)])
        XCTAssertFalse(balance.isSettled)
    }

    func testOddAmountSharesAddUpToTheAmount() {
        // 106.77 split 50/50 used to round to 53.38 + 53.38, losing a fils each time.
        let expenses = [
            Fixture.expense(Decimal(string: "106.77")!, paidBy: Fixture.b),
            Fixture.expense(Decimal(string: "43.85")!, paidBy: Fixture.b),
            Fixture.expense(Decimal(string: "10.01")!, paidBy: Fixture.a, shares: [Fixture.a: 33.33, Fixture.b: 66.67]),
        ]
        for e in expenses {
            XCTAssertEqual(e.shareAmount(for: Fixture.a) + e.shareAmount(for: Fixture.b), e.amount)
        }
        let balance = BalanceCalculator.month(month, expenses: expenses, settlements: [], members: Fixture.household().members)
        // What one member is owed is exactly what the other owes, so "to settle" matches.
        XCTAssertEqual(balance.net(for: Fixture.a), -balance.net(for: Fixture.b))
        XCTAssertEqual(balance.transfers.first?.amount, -balance.net(for: Fixture.a))
    }

    func testCustomRatioAndPersonalExpense() {
        let expenses = [
            Fixture.expense(1000, paidBy: Fixture.a, shares: [Fixture.a: 60, Fixture.b: 40]), // B owes 400
            Fixture.expense(80, paidBy: Fixture.b, shares: [Fixture.a: 0, Fixture.b: 100]),   // personal
        ]
        let balance = BalanceCalculator.month(month, expenses: expenses, settlements: [], members: Fixture.household().members)
        XCTAssertEqual(balance.transfers, [Transfer(from: Fixture.b, to: Fixture.a, amount: 400)])
    }

    func testSettlementCountsOnlyWhenBothConfirm() {
        let expenses = [Fixture.expense(300, paidBy: Fixture.a)]
        let members = Fixture.household().members

        let pending = Fixture.settlement(from: Fixture.b, to: Fixture.a, amount: 150, month: month, confirmedBy: [Fixture.b])
        var balance = BalanceCalculator.month(month, expenses: expenses, settlements: [pending], members: members)
        XCTAssertEqual(balance.transfers.first?.amount, 150)
        XCTAssertEqual(balance.pending.count, 1)
        XCTAssertFalse(balance.isSettled)

        var confirmed = pending
        confirmed.confirmations[Fixture.a] = Fixture.t0
        balance = BalanceCalculator.month(month, expenses: expenses, settlements: [confirmed], members: members)
        XCTAssertTrue(balance.transfers.isEmpty)
        XCTAssertTrue(balance.isSettled)
    }

    func testDeletedExpensesAreIgnored() {
        let expenses = [Fixture.expense(300), Fixture.expense(999, deleted: true)]
        let balance = BalanceCalculator.month(month, expenses: expenses, settlements: [], members: Fixture.household().members)
        XCTAssertEqual(balance.total, 300)
    }

    func testThreeWaySimplification() {
        let transfers = BalanceCalculator.simplify(["a": 90, "b": -60, "c": -30])
        XCTAssertEqual(Set(transfers), [Transfer(from: "b", to: "a", amount: 60), Transfer(from: "c", to: "a", amount: 30)])
    }

    func testSplitMath() {
        XCTAssertEqual(SplitMath.equal(["a", "b", "c"]).values.reduce(0, +), 100, accuracy: 0.001)
        XCTAssertTrue(SplitMath.isValid(SplitMath.normalize(["a": 3, "b": 1])))
        XCTAssertEqual(SplitMath.normalize(["a": 3, "b": 1])["a"], 75)

        var h = Fixture.household()
        h.defaultSplit = [Fixture.a: 100] // new member missing from the map
        XCTAssertEqual(h.effectiveDefaultSplit, [Fixture.a: 50, Fixture.b: 50])
    }

    func testMonthKeys() {
        XCTAssertEqual(MonthKey.offset("2026-01", by: -1), "2025-12")
        XCTAssertEqual(MonthKey.offset("2026-12", by: 1), "2027-01")
    }
}
