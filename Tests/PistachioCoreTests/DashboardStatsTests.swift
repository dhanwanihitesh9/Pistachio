import XCTest
@testable import PistachioCore

final class DashboardStatsTests: XCTestCase {
    private let cal = Calendar.current
    private var thisMonth: String { MonthKey.from(Fixture.t0) }
    private var lastMonthDate: Date { cal.date(byAdding: .month, value: -1, to: Fixture.t0)! }

    func testChangeAgainstLastMonthUsesTransactionDates() {
        let expenses = [
            Fixture.expense(150),
            Fixture.expense(100, date: lastMonthDate),
        ]
        let change = DashboardStats.change(expenses, month: thisMonth)
        XCTAssertEqual(change.current, 150)
        XCTAssertEqual(change.previous, 100)
        XCTAssertEqual(change.percent ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertNil(DashboardStats.change(expenses, month: MonthKey.offset(thisMonth, by: -1)).percent)
    }

    func testTopMerchantsAndRecurring() {
        let expenses = [
            Fixture.expense(10, merchant: "Starbucks"), Fixture.expense(12, merchant: "starbucks"),
            Fixture.expense(500, merchant: "Carrefour"), Fixture.expense(30, merchant: "Talabat"),
        ]
        let top = DashboardStats.topMerchants(expenses, month: thisMonth)
        XCTAssertEqual(top.first?.merchant, "Carrefour")
        XCTAssertEqual(top.count, 3)
        let recurring = DashboardStats.recurringThisMonth(expenses, month: thisMonth)
        XCTAssertEqual(recurring.map(\.count), [2])
        XCTAssertEqual(recurring.first?.average, 11)
    }

    func testSpendByCard() {
        let card = UUID()
        var a = Fixture.expense(100)
        a.accountID = card
        var b = Fixture.expense(50)
        b.accountID = card
        let c = Fixture.expense(25)
        let stats = DashboardStats.byAccount([a, b, c], month: thisMonth)
        XCTAssertEqual(stats.first?.accountID, card)
        XCTAssertEqual(stats.first?.total, 150)
        XCTAssertEqual(stats.last?.accountID, nil)
    }

    func testFilters() {
        let card = UUID()
        var groceries = Fixture.expense(100, merchant: "Lulu")
        groceries.accountID = card
        var personal = Fixture.expense(40, paidBy: Fixture.b, shares: [Fixture.a: 0, Fixture.b: 100], merchant: "Gym")
        personal.category = ExpenseCategory.health.rawValue
        let items = [groceries, personal]

        var f = ExpenseFilter()
        XCTAssertFalse(f.isActive)
        f.account = .some(card)
        XCTAssertEqual(items.filter(f.matches).map(\.merchant), ["Lulu"])
        f = ExpenseFilter(account: .some(nil))
        XCTAssertEqual(items.filter(f.matches).map(\.merchant), ["Gym"])
        f = ExpenseFilter(kind: .personal)
        XCTAssertEqual(items.filter(f.matches).map(\.merchant), ["Gym"])
        f = ExpenseFilter(category: .health, paidBy: Fixture.b)
        XCTAssertEqual(ExpenseFilter.total(items.filter(f.matches)), 40)
        f = ExpenseFilter(text: "lulu")
        XCTAssertEqual(items.filter(f.matches).count, 1)
    }

    func testDefaultMonthFallsBackToLatestWithData() {
        let now = cal.date(byAdding: .month, value: 2, to: Fixture.t0)!
        XCTAssertEqual(DashboardStats.defaultMonth([Fixture.expense(1)], now: now), thisMonth)
        XCTAssertEqual(DashboardStats.defaultMonth([], now: now), MonthKey.from(now))
    }

    func testBudgetSuggestionsAverageActiveMonthsRoundedUp() {
        let m1 = cal.date(byAdding: .month, value: -1, to: Fixture.t0)!
        let m2 = cal.date(byAdding: .month, value: -2, to: Fixture.t0)!
        let expenses = [Fixture.expense(420, date: m1), Fixture.expense(610, date: m2), Fixture.expense(9999)]
        let s = BudgetSuggester.suggest(expenses, before: thisMonth)
        XCTAssertEqual(s[.groceries], 550) // average 515 → 550
        XCTAssertEqual(BudgetSuggester.level(spent: 80, limit: 100), .warning)
        XCTAssertEqual(BudgetSuggester.level(spent: 100, limit: 100), .over)
        XCTAssertEqual(BudgetSuggester.level(spent: 10, limit: 100), .fine)
    }

    func testAllTimeBalance() {
        let expenses = [Fixture.expense(300), Fixture.expense(100, date: lastMonthDate)]
        let settlement = Fixture.settlement(from: Fixture.b, to: Fixture.a, amount: 50,
                                            month: MonthKey.from(lastMonthDate), confirmedBy: [Fixture.a, Fixture.b])
        let nets = BalanceCalculator.allTime(expenses: expenses, settlements: [settlement], members: Fixture.household().members)
        XCTAssertEqual(nets[Fixture.a], 150)
        XCTAssertEqual(nets[Fixture.b], -150)
    }

    func testCategoriesAreTwentyFourWithColours() {
        XCTAssertEqual(ExpenseCategory.allCases.count, 24)
        XCTAssertEqual(Set(ExpenseCategory.allCases.map(\.hex)).count, 24)
        XCTAssertEqual(ExpenseCategory.guess("NETFLIX.COM"), .streaming)
        XCTAssertEqual(ExpenseCategory.guess("DEWA bill"), .utilities)
        XCTAssertEqual(ExpenseCategory.guess("SALIK TOPUP"), .carMaintenance)
        XCTAssertEqual(ExpenseCategory.guess("VOX Cinemas entertainment"), .entertainment)
    }

    func testReportContainsSectionsAndEscapes() {
        let card = PaymentAccount(id: UUID(), householdID: Fixture.householdID, name: "ENBD <Visa>", kind: .creditCard,
                                  last4: "1234", owner: nil, updatedAt: Fixture.t0, updatedBy: Fixture.a, isDeleted: false)
        var e = Fixture.expense(Decimal(string: "1234.5")!, merchant: "Carrefour & Co")
        e.accountID = card.id
        let html = ReportBuilder.html(.init(household: Fixture.household(), month: thisMonth, expenses: [e],
                                            settlements: [], accounts: [card], insight: nil, generatedAt: Fixture.t0))
        for section in ["Summary", "Spending by category", "Member shares", "Spending by card or account", "Who owes whom", "All transactions"] {
            XCTAssertTrue(html.contains(section), section)
        }
        XCTAssertTrue(html.contains("Carrefour &amp; Co"))
        XCTAssertTrue(html.contains("ENBD &lt;Visa&gt; ··1234"))
        XCTAssertTrue(html.contains("AED 1,234.50"))
    }

    func testOlderSnapshotWithoutAccountsStillDecodes() throws {
        let snap = LedgerSnapshot(household: Fixture.household(), expenses: [Fixture.expense(5)])
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snap)) as! [String: Any]
        json.removeValue(forKey: "accounts")
        json.removeValue(forKey: "budgets")
        let decoded = try JSONDecoder().decode(LedgerSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.expenses.count, 1)
        XCTAssertTrue(decoded.accounts.isEmpty)
    }

    func testAccountsSync() throws {
        let card = PaymentAccount(id: UUID(), householdID: Fixture.householdID, name: "ADCB", kind: .creditCard,
                                  last4: "", owner: Fixture.b, updatedAt: Fixture.t0, updatedBy: Fixture.b, isDeleted: false)
        let local = LedgerSnapshot(household: Fixture.household())
        let remote = LedgerSnapshot(household: Fixture.household(), accounts: [card])
        let preview = try SyncEngine.preview(local: local, incoming: Fixture.bundle(remote))
        XCTAssertEqual(preview.accounts.added, 1)
        XCTAssertEqual(preview.merged.accounts.first?.name, "ADCB")
    }
}
