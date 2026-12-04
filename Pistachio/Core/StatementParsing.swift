import Foundation

/// One line pulled out of a bank or credit card statement, before the user reviews it.
struct ParsedTransaction: Codable, Hashable, Identifiable {
    var id = UUID()
    var date: Date
    var merchant: String
    var amount: Decimal
    var currency: String?
    var category: String
    /// Payments, refunds and cashback. Shown to the user but unticked by default.
    var isCredit: Bool

    private enum CodingKeys: String, CodingKey { case date, merchant, description, amount, currency, category, isCredit, type }

    init(date: Date, merchant: String, amount: Decimal, currency: String?, category: String, isCredit: Bool) {
        self.date = date
        self.merchant = merchant
        self.amount = amount
        self.currency = currency
        self.category = category
        self.isCredit = isCredit
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let dateText = (try? c.decode(String.self, forKey: .date)) ?? ""
        guard let date = StatementDates.parse(dateText) else {
            throw DecodingError.dataCorruptedError(forKey: .date, in: c, debugDescription: "Unrecognised date \(dateText)")
        }
        self.date = date
        merchant = (try? c.decode(String.self, forKey: .merchant))
            ?? (try? c.decode(String.self, forKey: .description)) ?? "Unknown"
        let raw: Decimal
        if let d = try? c.decode(Double.self, forKey: .amount) {
            raw = Decimal(string: String(format: "%.2f", d)) ?? Decimal(d)
        } else if let s = try? c.decode(String.self, forKey: .amount), let d = StatementNumbers.parse(s) {
            raw = d
        } else {
            throw DecodingError.dataCorruptedError(forKey: .amount, in: c, debugDescription: "Missing amount")
        }
        currency = try? c.decodeIfPresent(String.self, forKey: .currency)
        category = ExpenseCategory.guess((try? c.decode(String.self, forKey: .category)) ?? "other").rawValue
        let typeText: String? = try? c.decodeIfPresent(String.self, forKey: .type)
        let type = typeText?.lowercased() ?? ""
        let flagged: Bool? = try? c.decodeIfPresent(Bool.self, forKey: .isCredit)
        isCredit = flagged ?? (type == "credit" || raw < 0)
        amount = raw.magnitudeValue
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(StatementDates.iso.string(from: date), forKey: .date)
        try c.encode(merchant, forKey: .merchant)
        try c.encode(amount, forKey: .amount)
        try c.encodeIfPresent(currency, forKey: .currency)
        try c.encode(category, forKey: .category)
        try c.encode(isCredit, forKey: .isCredit)
    }
}

enum StatementDates {
    static let iso: DateFormatter = make("yyyy-MM-dd")
    private static let formats = [
        "yyyy-MM-dd", "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "dd.MM.yyyy", "dd MMM yyyy", "d MMM yyyy",
        "dd-MMM-yyyy", "dd MMM yy", "dd/MM/yy", "MMM d, yyyy", "yyyy/MM/dd", "MM/dd/yyyy",
    ]
    private static let formatters = formats.map(make)

    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = format
        f.isLenient = false
        return f
    }

    /// Day-first formats are tried before month-first, matching UAE, UK and India statements.
    static func parse(_ text: String) -> Date? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        for f in formatters {
            if let d = f.date(from: t) { return d }
        }
        if t.count > 10, let d = iso.date(from: String(t.prefix(10))) { return d }
        return nil
    }
}

enum StatementNumbers {
    /// Accepts "1,234.50", "-45", "(45.00)", "AED 45.00", "45.00 CR".
    static func parse(_ text: String) -> Decimal? {
        var t = text.trimmingCharacters(in: .whitespaces)
        var negative = false
        if t.hasPrefix("(") && t.hasSuffix(")") { negative = true }
        if t.uppercased().hasSuffix("CR") { negative = true }
        t = t.filter { $0.isNumber || $0 == "." || $0 == "-" }
        if t.hasPrefix("-") { negative = true; t.removeFirst() }
        guard !t.isEmpty, let value = Decimal(string: t, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return negative ? -value : value
    }
}

/// Reads simple CSV exports without any AI. Used when no AI endpoint is configured,
/// and as the cheaper first attempt for CSV files.
enum CSVStatementParser {
    static func parse(_ text: String) -> [ParsedTransaction] {
        let rows = text.split(whereSeparator: \.isNewline).map { splitRow(String($0)) }.filter { !$0.isEmpty }
        guard let headerIndex = rows.firstIndex(where: { row in
            let lower = row.map { $0.lowercased() }
            return lower.contains { $0.contains("date") } && lower.contains { $0.contains("amount") || $0.contains("debit") }
        }) else { return [] }

        let header = rows[headerIndex].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func col(_ names: [String]) -> Int? {
            for n in names { if let i = header.firstIndex(where: { $0.contains(n) }) { return i } }
            return nil
        }
        guard let dateCol = col(["transaction date", "date"]) else { return [] }
        let merchantCol = col(["merchant", "description", "details", "narration", "payee"])
        let amountCol = col(["amount"])
        let debitCol = col(["debit", "withdrawal"])
        let creditCol = col(["credit", "deposit"])
        let currencyCol = col(["currency"])
        let categoryCol = col(["category"])

        var result: [ParsedTransaction] = []
        for row in rows.dropFirst(headerIndex + 1) {
            func value(_ i: Int?) -> String? {
                guard let i, i < row.count else { return nil }
                let v = row[i].trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
            guard let dateText = value(dateCol), let date = StatementDates.parse(dateText) else { continue }
            var amount: Decimal?
            var isCredit = false
            if let a = value(amountCol).flatMap(StatementNumbers.parse) {
                amount = a.magnitudeValue
                isCredit = a < 0
            } else if let d = value(debitCol).flatMap(StatementNumbers.parse), d != 0 {
                amount = d.magnitudeValue
            } else if let c = value(creditCol).flatMap(StatementNumbers.parse), c != 0 {
                amount = c.magnitudeValue
                isCredit = true
            }
            guard let amount, amount > 0 else { continue }
            let merchant = value(merchantCol) ?? "Unknown"
            let category = value(categoryCol).map(ExpenseCategory.guess) ?? ExpenseCategory.guess(merchant)
            result.append(ParsedTransaction(
                date: date, merchant: merchant, amount: amount,
                currency: value(currencyCol), category: category.rawValue, isCredit: isCredit))
        }
        return result
    }

    static func splitRow(_ line: String) -> [String] {
        let separator: Character = line.filter { $0 == ";" }.count > line.filter { $0 == "," }.count ? ";" : ","
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var iterator = line.makeIterator()
        while let ch = iterator.next() {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == separator && !inQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        fields.append(current)
        return fields
    }
}

/// Flags statement lines that are probably already in the ledger, for example when both
/// partners upload the same joint card statement.
enum DuplicateDetector {
    static func isLikelyDuplicate(_ t: ParsedTransaction, existing: [Expense], calendar: Calendar = .current) -> Bool {
        existing.contains { e in
            guard !e.isDeleted, e.amount == t.amount else { return false }
            let days = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: e.date),
                                                   to: calendar.startOfDay(for: t.date)).day ?? 99)
            guard days <= 2 else { return false }
            return similar(e.merchant, t.merchant)
        }
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        func tokens(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 2 })
        }
        let ta = tokens(a), tb = tokens(b)
        if ta.isEmpty || tb.isEmpty { return a.lowercased() == b.lowercased() }
        return !ta.isDisjoint(with: tb)
    }
}

/// Splits long statement text into pieces that fit comfortably in one model request.
enum StatementChunker {
    static func chunks(_ text: String, maxCharacters: Int = 12_000) -> [String] {
        var result: [String] = []
        var current = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if current.count + line.count + 1 > maxCharacters, !current.isEmpty {
                result.append(current)
                current = ""
            }
            current += String(line) + "\n"
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(current) }
        return result
    }
}
