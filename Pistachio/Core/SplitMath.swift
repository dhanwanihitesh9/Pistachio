import Foundation

enum SplitMath {
    /// Equal percentages that sum to exactly 100 (the remainder lands on the first members).
    static func equal(_ members: [MemberID]) -> [MemberID: Double] {
        guard !members.isEmpty else { return [:] }
        let base = (100.0 / Double(members.count) * 100).rounded(.down) / 100
        var result = Dictionary(uniqueKeysWithValues: members.map { ($0, base) })
        var remainder = ((100 - base * Double(members.count)) * 100).rounded()
        var i = 0
        while remainder > 0 {
            result[members[i % members.count]]! += 0.01
            remainder -= 1
            i += 1
        }
        return result.mapValues { ($0 * 100).rounded() / 100 }
    }

    /// Scales arbitrary non-negative weights so they sum to 100.
    static func normalize(_ weights: [MemberID: Double]) -> [MemberID: Double] {
        let clean = weights.mapValues { max(0, $0) }
        let total = clean.values.reduce(0, +)
        guard total > 0 else { return equal(clean.keys.sorted()) }
        return clean.mapValues { ($0 / total * 10000).rounded() / 100 }
    }

    /// The whole amount on one member (a personal expense).
    static func solely(_ member: MemberID, among members: [MemberID]) -> [MemberID: Double] {
        var result = Dictionary(uniqueKeysWithValues: members.map { ($0, 0.0) })
        result[member] = 100
        return result
    }

    static func isValid(_ shares: [MemberID: Double]) -> Bool {
        abs(shares.values.reduce(0, +) - 100) < 0.05 && shares.values.allSatisfy { $0 >= 0 }
    }

    /// Short label such as "60 / 40" or "33.33 / 66.67" in member order.
    static func label(_ shares: [MemberID: Double], members: [Member]) -> String {
        members.map { percentText(shares[$0.id] ?? 0) }.joined(separator: " / ")
    }

    /// A share as typed by people: up to two decimals, no trailing zeros ("50", "33.5", "33.33").
    static func percentText(_ value: Double) -> String {
        var text = String(format: "%.2f", (value * 100).rounded() / 100)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// Reads a typed percentage ("33.33", "33,33", "33.333 %"), clamped to 0...100 and rounded to 2 decimals.
    static func parsePercent(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: ",", with: ".")
            .filter { $0.isNumber || $0 == "." }
        guard let value = Double(cleaned) else { return nil }
        return (min(100, max(0, value)) * 100).rounded() / 100
    }

    /// Sets one member's share and spreads the rest over the others in proportion to their current
    /// shares (equally if they're all 0). Shares are kept to 2 decimals and always total exactly 100.
    static func rebalance(_ shares: [MemberID: Double], setting id: MemberID, to value: Double, among ids: [MemberID]) -> [MemberID: Double] {
        let value = (min(100, max(0, value)) * 100).rounded() / 100
        let others = ids.filter { $0 != id }
        guard !others.isEmpty else { return [id: 100] }
        let remaining = 100 - value
        let otherTotal = others.reduce(0) { $0 + max(0, shares[$1] ?? 0) }
        var result: [MemberID: Double] = [id: value]
        var assigned = 0.0
        for (i, o) in others.enumerated() {
            if i == others.count - 1 {
                // The last one takes the rounding remainder so the total is exactly 100.
                result[o] = ((remaining - assigned) * 100).rounded() / 100
            } else {
                let raw = otherTotal > 0 ? max(0, shares[o] ?? 0) / otherTotal * remaining : remaining / Double(others.count)
                let rounded = (raw * 100).rounded() / 100
                result[o] = rounded
                assigned += rounded
            }
        }
        return result
    }
}
