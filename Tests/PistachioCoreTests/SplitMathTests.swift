import XCTest
@testable import PistachioCore

final class SplitMathTests: XCTestCase {
    private let ids: [MemberID] = ["a", "b", "c"]

    func testTypedShareKeepsTwoDecimalsAndTotalIsExactly100() {
        let start = SplitMath.equal(ids)
        let result = SplitMath.rebalance(start, setting: "a", to: 33.335, among: ids)
        XCTAssertEqual(result["a"], 33.34)
        XCTAssertEqual(result.values.reduce(0, +), 100, accuracy: 0.0001)
        XCTAssertTrue(SplitMath.isValid(result))
    }

    func testTwoMembers() {
        let result = SplitMath.rebalance(["a": 50, "b": 50], setting: "a", to: 62.5, among: ["a", "b"])
        XCTAssertEqual(result["a"], 62.5)
        XCTAssertEqual(result["b"], 37.5)
    }

    func testOthersSplitEquallyWhenAllZero() {
        let result = SplitMath.rebalance(["a": 100, "b": 0, "c": 0], setting: "a", to: 40, among: ids)
        XCTAssertEqual(result["b"], 30)
        XCTAssertEqual(result["c"], 30)
    }

    func testClampsOutOfRange() {
        let result = SplitMath.rebalance(["a": 50, "b": 50], setting: "a", to: 140, among: ["a", "b"])
        XCTAssertEqual(result["a"], 100)
        XCTAssertEqual(result["b"], 0)
    }

    func testParseAndFormatPercent() {
        XCTAssertEqual(SplitMath.parsePercent("33,33"), 33.33)
        XCTAssertEqual(SplitMath.parsePercent("12.345 %"), 12.35)
        XCTAssertEqual(SplitMath.parsePercent("250"), 100)
        XCTAssertNil(SplitMath.parsePercent(""))
        XCTAssertEqual(SplitMath.percentText(50), "50")
        XCTAssertEqual(SplitMath.percentText(33.5), "33.5")
        XCTAssertEqual(SplitMath.percentText(33.333), "33.33")
        XCTAssertEqual(SplitMath.percentText(0), "0")
    }
}
