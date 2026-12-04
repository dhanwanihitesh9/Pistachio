import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PistachioCore

final class StatementParsingTests: XCTestCase {
    func testCSVWithAmountColumn() {
        let csv = """
        Date,Merchant,Category,Amount,Currency
        2026-01-15,Carrefour,Groceries,450.50,AED
        2026-01-16,Emirates Petrol,Fuel,280.00,AED
        2026-01-20,Card payment,,-1000.00,AED
        """
        let rows = CSVStatementParser.parse(csv)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].amount, Decimal(string: "450.50"))
        XCTAssertEqual(rows[0].category, ExpenseCategory.groceries.rawValue)
        XCTAssertEqual(rows[1].category, ExpenseCategory.fuel.rawValue)
        XCTAssertTrue(rows[2].isCredit)
    }

    func testCSVWithDebitCreditColumnsAndQuotes() {
        let csv = """
        Account statement
        Transaction Date,Description,Debit,Credit
        15/01/2026,"NOON.COM, DUBAI",\"1,250.00\",
        16/01/2026,SALARY,,15000.00
        """
        let rows = CSVStatementParser.parse(csv)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].merchant, "NOON.COM, DUBAI")
        XCTAssertEqual(rows[0].amount, 1250)
        XCTAssertFalse(rows[0].isCredit)
        XCTAssertTrue(rows[1].isCredit)
    }

    func testAIAnswerDecodingIsLenient() throws {
        let answer = """
        Here you go:
        ```json
        {"transactions":[
          {"date":"2026-02-03","merchant":"Talabat","amount":"AED 64.50","category":"Food delivery","type":"debit"},
          {"date":"not a date","merchant":"Broken","amount":1},
          {"date":"04/02/2026","description":"Refund AMAZON","amount":-120,"category":"shopping"}
        ]}
        ```
        """
        let rows = try StatementPrompt.decode(answer)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].amount, Decimal(string: "64.50"))
        XCTAssertEqual(rows[0].category, ExpenseCategory.dining.rawValue)
        XCTAssertEqual(rows[1].merchant, "Refund AMAZON")
        XCTAssertEqual(rows[1].amount, 120)
        XCTAssertTrue(rows[1].isCredit)
    }

    func testInsightAnswerDecoding() throws {
        let answer = #"{"summary":"Dining is up.","savings":[{"title":"Cook more","detail":"…","estimatedMonthlySaving":300}],"cards":[],"platforms":[{"title":"Switch","detail":"x","provider":"Y"}],"habits":[]}"#
        let decoded = try InsightPrompt.decode(answer)
        XCTAssertEqual(decoded.summary, "Dining is up.")
        XCTAssertEqual(decoded.savings.first?.estimatedMonthlySaving, "300")
        XCTAssertEqual(decoded.platforms.first?.provider, "Y")
    }

    func testDuplicateDetection() {
        let existing = [Fixture.expense(Decimal(string: "45.00")!, merchant: "Starbucks Dubai Mall")]
        let same = ParsedTransaction(date: Fixture.t0.addingTimeInterval(86_400), merchant: "STARBUCKS", amount: 45,
                                     currency: "AED", category: "dining", isCredit: false)
        let different = ParsedTransaction(date: Fixture.t0, merchant: "Costa", amount: 45,
                                          currency: "AED", category: "dining", isCredit: false)
        XCTAssertTrue(DuplicateDetector.isLikelyDuplicate(same, existing: existing))
        XCTAssertFalse(DuplicateDetector.isLikelyDuplicate(different, existing: existing))
    }

    func testChunking() {
        let text = (0..<1000).map { "line \($0) with some statement text" }.joined(separator: "\n")
        let chunks = StatementChunker.chunks(text, maxCharacters: 5000)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 5000 })
        XCTAssertEqual(chunks.joined().split(separator: "\n").count, 1000)
    }

    func testInsightSummaryHasNoNamesOrNotes() throws {
        var e = Fixture.expense(200)
        e.note = "secret note"
        let summary = SpendingSummary.build(household: Fixture.household(), expenses: [e], budgets: [],
                                            focusMonth: MonthKey.from(Fixture.t0))
        let json = String(decoding: try JSONEncoder().encode(summary), as: UTF8.self)
        XCTAssertFalse(json.contains("secret note"))
        XCTAssertFalse(json.contains("Hitesh"))
        XCTAssertTrue(json.contains("groceries"))
    }

    func testAIRequestUsesConfiguredHeaderAndQuery() throws {
        var config = AIConfiguration()
        config.baseURL = "https://example.openai.azure.com/openai/deployments/d/"
        config.authHeader = "api-key"
        config.authPrefix = ""
        config.queryItems = ["api-version": "2024-10-21"]
        let request = try AIClient(configuration: config, apiKey: "k").makeRequest([ChatMessage(role: "user", content: "hi")])
        XCTAssertEqual(request.url?.absoluteString,
                       "https://example.openai.azure.com/openai/deployments/d/chat/completions?api-version=2024-10-21")
        XCTAssertEqual(request.value(forHTTPHeaderField: "api-key"), "k")
    }
}
