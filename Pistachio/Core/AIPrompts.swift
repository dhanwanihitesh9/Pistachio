import Foundation

// MARK: - Statement parsing

enum StatementPrompt {
    static func messages(statementText: String, currency: String, today: Date = Date()) -> [ChatMessage] {
        let categories = ExpenseCategory.allCases.map(\.rawValue).joined(separator: ", ")
        let system = """
        You extract transactions from bank and credit card statements. Respond with JSON only.
        """
        let user = """
        Extract every transaction from the statement text below.

        Return exactly this JSON shape:
        {"transactions":[{"date":"YYYY-MM-DD","merchant":"clean merchant name","amount":123.45,"currency":"\(currency)","category":"one of: \(categories)","type":"debit or credit"}]}

        Rules:
        - "amount" is always a positive number. Use "type":"credit" for payments to the card, refunds, cashback and salary; "debit" for spending.
        - Skip opening and closing balances, totals, minimum due lines and interest rate tables.
        - Clean merchant names: "CARREFOUR MOE DUBAI AE" becomes "Carrefour".
        - Use the statement's year. If it is missing, assume the most recent date not after \(StatementDates.iso.string(from: today)).
        - If a currency isn't shown, use \(currency). For foreign spend, report the billed amount in \(currency) when shown.

        Statement text:
        \(statementText)
        """
        return [ChatMessage(role: "system", content: system), ChatMessage(role: "user", content: user)]
    }

    static func decode(_ answer: String) throws -> [ParsedTransaction] {
        struct Envelope: Decodable {
            var transactions: [Lossy<ParsedTransaction>]
        }
        let data = try AIClient.jsonObjectData(from: answer)
        do {
            return try JSONDecoder().decode(Envelope.self, from: data).transactions.compactMap(\.value)
        } catch {
            throw AIError.unreadableJSON(error.localizedDescription)
        }
    }
}

/// Decodes an element if it can and drops it otherwise, so one malformed line from the
/// model doesn't throw away a whole statement.
struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: - Spending insights

/// The only data sent to the AI for insights: totals per category and top merchants.
/// Individual transactions, notes and member names never leave the phone.
struct SpendingSummary: Codable, Equatable {
    struct Month: Codable, Equatable {
        var month: String
        var total: Double
        var byCategory: [String: Double]
        var topMerchants: [MerchantTotal]
    }
    struct MerchantTotal: Codable, Equatable {
        var merchant: String
        var total: Double
        var count: Int
    }
    var currency: String
    var region: String
    var householdSize: Int
    var focusMonth: String
    var months: [Month]
    var recurringMerchants: [String]
    var budgets: [String: Double]

    static func build(
        household: Household,
        expenses: [Expense],
        budgets: [Budget],
        focusMonth: String,
        monthsBack: Int = 6
    ) -> SpendingSummary {
        let live = expenses.filter { !$0.isDeleted }
        let keys = (0..<monthsBack).map { MonthKey.offset(focusMonth, by: -$0) }
        let months: [Month] = keys.compactMap { key in
            let items = live.filter { $0.monthKey == key }
            guard !items.isEmpty else { return nil }
            var byCategory: [String: Double] = [:]
            var byMerchant: [String: (Double, Int)] = [:]
            for e in items {
                byCategory[e.categoryValue.rawValue, default: 0] += e.amount.doubleValue
                let m = e.merchant.trimmingCharacters(in: .whitespaces)
                byMerchant[m, default: (0, 0)].0 += e.amount.doubleValue
                byMerchant[m, default: (0, 0)].1 += 1
            }
            let top = byMerchant.sorted { $0.value.0 > $1.value.0 }.prefix(10)
                .map { MerchantTotal(merchant: $0.key, total: ($0.value.0 * 100).rounded() / 100, count: $0.value.1) }
            return Month(
                month: key,
                total: (items.reduce(0) { $0 + $1.amount.doubleValue } * 100).rounded() / 100,
                byCategory: byCategory.mapValues { ($0 * 100).rounded() / 100 },
                topMerchants: Array(top))
        }
        let recurring = LocalInsights.recurring(expenses: live, endingAt: focusMonth).map(\.merchant)
        let budgetMap = Dictionary(
            budgets.filter { !$0.isDeleted }.map { ($0.category, $0.monthlyLimit.doubleValue) },
            uniquingKeysWith: { a, _ in a })
        return SpendingSummary(
            currency: household.currency, region: household.region, householdSize: household.members.count,
            focusMonth: focusMonth, months: months, recurringMerchants: recurring, budgets: budgetMap)
    }
}

enum InsightPrompt {
    static func messages(summary: SpendingSummary) throws -> [ChatMessage] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(data: try encoder.encode(summary), encoding: .utf8) ?? "{}"
        let region = summary.region.isEmpty ? "the household's country" : summary.region
        let system = """
        You are a practical household finance coach for families in \(region). You give specific, \
        actionable advice using products and services that are really available in \(region). Respond with JSON only.
        """
        let user = """
        Here is a household's spending summary (amounts in \(summary.currency)). The month to focus on is \(summary.focusMonth); earlier months are for comparison.

        \(json)

        Return exactly this JSON shape:
        {
          "summary": "Saving strategy: 3-4 sentences comparing this month with earlier months and with typical households in \(region) of this size, and what stands out",
          "savings": [{"title":"", "detail":"", "estimatedMonthlySaving":"amount in \(summary.currency)"}],
          "platforms": [{"title":"", "provider":"", "detail":"a cheaper provider, store, plan or app for a specific category (telecom, groceries, utilities, delivery, insurance...)", "estimatedMonthlySaving":""}],
          "cards": [{"title":"card name", "provider":"bank", "detail":"why it fits the top categories, annual fee, minimum salary, cashback or points", "estimatedMonthlySaving":""}],
          "subscriptions": [{"title":"subscription", "detail":"keep, downgrade, share on a family plan or cancel, and why", "estimatedMonthlySaving":""}],
          "habits": [{"title":"", "detail":"a spending habit to review, grounded in the numbers above"}],
          "tips": [{"title":"", "detail":"bonus tips: cashback or rewards apps, VAT and fees to watch, high-yield savings accounts or other ways to grow money", "provider":""}]
        }

        Give 3-5 items in each list (subscriptions may be shorter if there are few). Base every point on the numbers \
        in the summary. Use recurringMerchants for the subscription audit. Flag categories above their budget. \
        Name providers, cards and apps that are current in \(region), and say when an offer should be double-checked.
        """
        return [ChatMessage(role: "system", content: system), ChatMessage(role: "user", content: user)]
    }

    struct Answer: Decodable {
        var summary: String
        var savings: [Suggestion]
        var cards: [Suggestion]
        var platforms: [Suggestion]
        var habits: [Suggestion]
        var subscriptions: [Suggestion]
        var tips: [Suggestion]

        private enum CodingKeys: String, CodingKey { case summary, savings, cards, platforms, habits, subscriptions, tips }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
            func list(_ key: CodingKeys) -> [Suggestion] {
                ((try? c.decode([Lossy<Suggestion>].self, forKey: key)) ?? []).compactMap(\.value)
            }
            savings = list(.savings)
            cards = list(.cards)
            platforms = list(.platforms)
            habits = list(.habits)
            subscriptions = list(.subscriptions)
            tips = list(.tips)
        }
    }

    static func decode(_ answer: String) throws -> Answer {
        let data = try AIClient.jsonObjectData(from: answer)
        do {
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw AIError.unreadableJSON(error.localizedDescription)
        }
    }
}

// MARK: - Insights that need no AI

enum LocalInsights {
    struct CategoryChange: Identifiable, Equatable {
        var category: ExpenseCategory
        var current: Decimal
        var previous: Decimal
        var id: String { category.rawValue }
        var change: Decimal { current - previous }
    }

    struct Recurring: Identifiable, Equatable {
        var merchant: String
        var averageAmount: Decimal
        var months: Int
        var id: String { merchant }
    }

    static func categoryTotals(_ expenses: [Expense], month: String) -> [ExpenseCategory: Decimal] {
        var totals: [ExpenseCategory: Decimal] = [:]
        for e in expenses where !e.isDeleted && e.monthKey == month {
            totals[e.categoryValue, default: 0] += e.amount
        }
        return totals
    }

    /// Categories ordered by the biggest increase versus the previous month.
    static func biggestChanges(_ expenses: [Expense], month: String) -> [CategoryChange] {
        let now = categoryTotals(expenses, month: month)
        let before = categoryTotals(expenses, month: MonthKey.offset(month, by: -1))
        return Set(now.keys).union(before.keys)
            .map { CategoryChange(category: $0, current: now[$0] ?? 0, previous: before[$0] ?? 0) }
            .sorted { $0.change > $1.change }
    }

    /// Merchants charged in at least 3 of the last 4 months with a similar amount: likely subscriptions or bills.
    static func recurring(expenses: [Expense], endingAt month: String) -> [Recurring] {
        let window = Set((0..<4).map { MonthKey.offset(month, by: -$0) })
        var byMerchant: [String: [String: Decimal]] = [:]
        for e in expenses where !e.isDeleted && window.contains(e.monthKey) {
            let key = e.merchant.lowercased().trimmingCharacters(in: .whitespaces)
            byMerchant[key, default: [:]][e.monthKey, default: 0] += e.amount
        }
        return byMerchant.compactMap { merchant, perMonth -> Recurring? in
            guard perMonth.count >= 3 else { return nil }
            let amounts = perMonth.values.map(\.doubleValue)
            let avg = amounts.reduce(0, +) / Double(amounts.count)
            guard avg > 0, amounts.allSatisfy({ abs($0 - avg) / avg < 0.25 }) else { return nil }
            let display = expenses.first { $0.merchant.lowercased().trimmingCharacters(in: .whitespaces) == merchant }?.merchant ?? merchant
            return Recurring(merchant: display, averageAmount: Decimal(avg).rounded(2), months: perMonth.count)
        }
        .sorted { $0.averageAmount > $1.averageAmount }
    }
}
