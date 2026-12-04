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

    /// Short label such as "60 / 40" in member order.
    static func label(_ shares: [MemberID: Double], members: [Member]) -> String {
        members.map { String(format: "%.0f", shares[$0.id] ?? 0) }.joined(separator: " / ")
    }
}
