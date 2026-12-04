import XCTest
@testable import PistachioCore

final class SavingsGoalTests: XCTestCase {
    private let cal = Calendar.current
    private var now: String { MonthKey.from(Fixture.t0) }
    private func date(_ monthsBack: Int) -> Date { cal.date(byAdding: .month, value: -monthsBack, to: Fixture.t0)! }

    private func goal(owner: MemberID?, start: String) -> SavingsGoal {
        SavingsGoal(id: UUID(), householdID: Fixture.householdID, owner: owner, title: "Pistachio tres leches",
                    emoji: "🍰", target: 300, startMonth: start, updatedAt: Fixture.t0, updatedBy: Fixture.a,
                    isDeleted: false)
    }

    func testSavedCountsFinishedMonthsBelowUsualOnly() {
        // Three usual months at 1,000, then 700 (saves 300), then 1,200 (saves nothing).
        let expenses = [
            Fixture.expense(1000, date: date(5)), Fixture.expense(1000, date: date(4)), Fixture.expense(1000, date: date(3)),
            Fixture.expense(700, date: date(2)), Fixture.expense(1200, date: date(1)),
            Fixture.expense(50, date: Fixture.t0),
        ]
        let g = goal(owner: nil, start: MonthKey.offset(now, by: -2))
        let p = SavingsProgress.progress(for: g, expenses: expenses, now: now)
        XCTAssertEqual(p.months.map(\.saved), [300, 0])
        XCTAssertEqual(p.saved, 300)
        XCTAssertEqual(p.fraction(of: g.target), 1)
        XCTAssertEqual(p.current.spent, 50)
        XCTAssertEqual(SavingsProgress.slices(p.saved), 10)
    }

    func testPersonalGoalUsesMemberShare() {
        let expenses = [
            Fixture.expense(400, date: date(2)),
            Fixture.expense(200, date: date(1)),
            Fixture.expense(100, shares: [Fixture.b: 100], date: date(1)),
        ]
        let g = goal(owner: Fixture.a, start: MonthKey.offset(now, by: -1))
        let p = SavingsProgress.progress(for: g, expenses: expenses, now: now)
        // Member A's share went from 200 to 100.
        XCTAssertEqual(p.saved, 100)
    }

    func testGoalsSyncAndOldFilesStillRead() throws {
        var local = LedgerSnapshot(household: Fixture.household())
        var remote = local
        remote.goals = [goal(owner: Fixture.b, start: now)]
        let preview = try SyncEngine.preview(local: local, incoming: Fixture.bundle(remote))
        XCTAssertEqual(preview.goals.added, 1)
        local = preview.merged
        XCTAssertEqual(local.goals.count, 1)

        let json = #"{"household":\#(String(data: try JSONEncoder().encode(Fixture.household()), encoding: .utf8)!)}"#
        let decoded = try JSONDecoder().decode(LedgerSnapshot.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.goals.isEmpty)
    }

    func testLegacyCategoriesMapToNewList() {
        XCTAssertEqual(ExpenseCategory(stored: "foodDelivery"), .dining)
        XCTAssertEqual(ExpenseCategory(stored: "telecom"), .utilities)
        XCTAssertEqual(ExpenseCategory(stored: "nonsense"), .other)
        XCTAssertEqual(ExpenseCategory.allCases.count, 24)
        XCTAssertEqual(Set(ExpenseCategory.allCases.map { $0.hex.lowercased() }).count, 24)
        XCTAssertEqual(ExpenseCategory.guess("TALABAT DUBAI"), .dining)
        XCTAssertEqual(ExpenseCategory.guess("ZARA MALL OF EMIRATES"), .clothing)
    }
}
