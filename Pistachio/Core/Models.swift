import Foundation

// MARK: - Identifiers

typealias MemberID = String
typealias HouseholdID = String

// MARK: - Sync record contract

/// Every record that travels between phones carries its own identity, a last-writer
/// stamp and a tombstone flag. Deleting a record never removes it from disk; it flips
/// `isDeleted` so the deletion can be synced to the other household members.
protocol SyncRecord: Codable, Identifiable where ID == UUID {
    var id: UUID { get }
    var householdID: HouseholdID { get }
    var updatedAt: Date { get set }
    var updatedBy: MemberID { get set }
    var isDeleted: Bool { get set }
}

extension SyncRecord {
    /// Deterministic ordering used for last-writer-wins. Ties on time fall back to the
    /// member id so that both phones always pick the same winner.
    func isNewer(than other: Self) -> Bool {
        if updatedAt != other.updatedAt { return updatedAt > other.updatedAt }
        return updatedBy > other.updatedBy
    }
}

// MARK: - Household

struct Member: Codable, Identifiable, Hashable {
    var id: MemberID
    var name: String
    var emoji: String
    var joinedAt: Date
    var updatedAt: Date
}

struct Household: Codable, Equatable {
    var id: HouseholdID
    var name: String
    /// ISO 4217 code, e.g. "AED".
    var currency: String
    /// Free text used to steer AI recommendations, e.g. "UAE".
    var region: String
    var members: [Member]
    /// Default split percentages per member. Members missing from the map fall back to an equal split.
    var defaultSplit: [MemberID: Double]
    /// Stamp for the household-level settings (name, currency, region, split).
    var updatedAt: Date
    var updatedBy: MemberID

    func member(_ id: MemberID) -> Member? { members.first { $0.id == id } }
    func name(of id: MemberID) -> String { member(id)?.name ?? "Unknown" }

    /// The split to apply to a new shared expense, always covering every member and summing to 100.
    var effectiveDefaultSplit: [MemberID: Double] {
        let ids = members.map(\.id)
        guard !ids.isEmpty else { return [:] }
        let covered = ids.allSatisfy { defaultSplit[$0] != nil }
        let total = ids.reduce(0) { $0 + (defaultSplit[$1] ?? 0) }
        if covered && total > 0 {
            return SplitMath.normalize(Dictionary(uniqueKeysWithValues: ids.map { ($0, defaultSplit[$0] ?? 0) }))
        }
        return SplitMath.equal(ids)
    }

    /// Short, human friendly household code such as `HH-7K2Q9M`.
    static func makeID() -> HouseholdID {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let code = String((0..<6).map { _ in alphabet.randomElement()! })
        return "HH-\(code)"
    }

    static func normalizeID(_ raw: String) -> HouseholdID {
        var s = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        if s.hasPrefix("HH") { s.removeFirst(2) }
        return "HH-\(s)"
    }
}

// MARK: - Expenses

enum ExpenseSource: String, Codable, Hashable {
    case manual
    case statement
}

struct Expense: SyncRecord, Hashable {
    var id: UUID
    var householdID: HouseholdID
    var date: Date
    var merchant: String
    var note: String
    var amount: Decimal
    var currency: String
    /// Raw value of `ExpenseCategory`; stored as a string so newer app versions can add categories.
    var category: String
    var paidBy: MemberID
    /// Percent of `amount` each member is responsible for. Sums to 100.
    var shares: [MemberID: Double]
    /// The card or account it was paid with (`PaymentAccount.id`). Optional so older data still reads.
    var accountID: UUID? = nil
    var source: ExpenseSource
    var statementName: String?
    var createdBy: MemberID
    var createdAt: Date
    var updatedAt: Date
    var updatedBy: MemberID
    var isDeleted: Bool

    var monthKey: String { MonthKey.from(date) }
    var categoryValue: ExpenseCategory { ExpenseCategory(stored: category) }
    /// True when someone other than the payer carries part of the cost.
    var isShared: Bool { shares.contains { $0.key != paidBy && $0.value > 0 } }

    func shareAmount(for member: MemberID) -> Decimal {
        shareAmounts[member] ?? 0
    }

    /// Each member's share in currency, rounded to fils/cents so the shares always add up to
    /// exactly `amount`. Rounding every share on its own loses a cent on odd amounts
    /// (106.77 split 50/50 would be 53.38 + 53.38), which made "you're owed" and "to settle"
    /// disagree and left a balance that could never be settled to zero. The rounding
    /// remainder goes to the member with the largest share (ties go to the lowest id), so every
    /// phone works out the same split.
    var shareAmounts: [MemberID: Decimal] {
        let members = shares.filter { $0.value > 0 }.map(\.key).sorted()
        guard !members.isEmpty else { return [:] }
        var result: [MemberID: Decimal] = [:]
        for m in members { result[m] = (amount * Decimal(shares[m]!) / 100).rounded(2) }
        let remainder = amount - result.values.reduce(0, +)
        // Only tidy up rounding; a split that doesn't add up to 100% is left as it is.
        if remainder != 0, abs(shares.values.reduce(0, +) - 100) < 0.05 {
            let largest = members.max { (shares[$0]!, $1) < (shares[$1]!, $0) }!
            result[largest]! += remainder
        }
        return result
    }
}

/// The household's 24 categories, matching the earlier web app's list, each with a fixed colour.
/// Stored by raw value, so new app versions can add categories without breaking sync.
enum ExpenseCategory: String, CaseIterable, Codable, Identifiable {
    case housingRent, utilities, groceries, dining, barNightlife, fuel, publicTransport, carMaintenance
    case shopping, clothing, entertainment, streaming, health, medical, personalCare, travel
    case education, gifts, insurance, debt, subscriptions, generalMerchandise, fees, other

    var id: String { rawValue }

    /// Reads a stored category, including names used by earlier builds of the app.
    init(stored raw: String) {
        if let c = ExpenseCategory(rawValue: raw) { self = c; return }
        let legacy: [String: ExpenseCategory] = [
            "telecom": .utilities, "foodDelivery": .dining, "transport": .publicTransport,
            "carCosts": .carMaintenance, "fitness": .health, "kids": .education,
            "home": .generalMerchandise, "charity": .gifts,
        ]
        self = legacy[raw] ?? .other
    }

    var title: String {
        switch self {
        case .housingRent: return "Housing & Rent"
        case .utilities: return "Utilities"
        case .groceries: return "Groceries"
        case .dining: return "Dining Out"
        case .barNightlife: return "Bar & Nightlife"
        case .fuel: return "Gas & Fuel"
        case .publicTransport: return "Public Transportation"
        case .carMaintenance: return "Automotive Maintenance"
        case .shopping: return "Shopping & Retail"
        case .clothing: return "Clothing"
        case .entertainment: return "Entertainment & Arts"
        case .streaming: return "Streaming Services"
        case .health: return "Health & Wellness"
        case .medical: return "Medical & Pharmacy"
        case .personalCare: return "Personal Care"
        case .travel: return "Travel & Lodging"
        case .education: return "Education"
        case .gifts: return "Gifts & Donations"
        case .insurance: return "Insurance"
        case .debt: return "Debt & Loan Payments"
        case .subscriptions: return "Software & Subscriptions"
        case .generalMerchandise: return "General Merchandise"
        case .fees: return "Fees & Interest"
        case .other: return "Uncategorized"
        }
    }

    var symbol: String {
        switch self {
        case .housingRent: return "house"
        case .utilities: return "bolt"
        case .groceries: return "cart"
        case .dining: return "fork.knife"
        case .barNightlife: return "wineglass"
        case .fuel: return "fuelpump"
        case .publicTransport: return "bus"
        case .carMaintenance: return "wrench.and.screwdriver"
        case .shopping: return "bag"
        case .clothing: return "tshirt"
        case .entertainment: return "theatermasks"
        case .streaming: return "play.tv"
        case .health: return "heart"
        case .medical: return "cross.case"
        case .personalCare: return "sparkles"
        case .travel: return "airplane"
        case .education: return "book"
        case .gifts: return "gift"
        case .insurance: return "shield"
        case .debt: return "banknote"
        case .subscriptions: return "repeat"
        case .generalMerchandise: return "shippingbox"
        case .fees: return "percent"
        case .other: return "square.grid.2x2"
        }
    }

    /// Fixed colour as hex, so the donut, chips and PDF report always agree. These are the
    /// web app's colours, except Entertainment, General Merchandise and Fees, which shared a
    /// colour with another category there and now have their own.
    var hex: String {
        switch self {
        case .housingRent: return "#8b5cf6"
        case .utilities: return "#3b82f6"
        case .groceries: return "#10b981"
        case .dining: return "#f59e0b"
        case .barNightlife: return "#ec4899"
        case .fuel: return "#ef4444"
        case .publicTransport: return "#06b6d4"
        case .carMaintenance: return "#84cc16"
        case .shopping: return "#f97316"
        case .clothing: return "#a855f7"
        case .entertainment: return "#eab308"
        case .streaming: return "#6366f1"
        case .health: return "#14b8a6"
        case .medical: return "#dc2626"
        case .personalCare: return "#db2777"
        case .travel: return "#0ea5e9"
        case .education: return "#2563eb"
        case .gifts: return "#d946ef"
        case .insurance: return "#7c3aed"
        case .debt: return "#ea580c"
        case .subscriptions: return "#4f46e5"
        case .generalMerchandise: return "#a16207"
        case .fees: return "#9f1239"
        case .other: return "#6b7280"
        }
    }

    /// Best effort mapping from whatever label an LLM, CSV or merchant name gives us.
    static func guess(_ label: String) -> ExpenseCategory {
        let l = label.lowercased()
        if let exact = ExpenseCategory.allCases.first(where: { $0.rawValue.lowercased() == l || $0.title.lowercased() == l }) {
            return exact
        }
        let table: [(String, ExpenseCategory)] = [
            ("talabat", .dining), ("deliveroo", .dining), ("noon food", .dining), ("careem food", .dining),
            ("delivery", .dining), ("netflix", .streaming), ("shahid", .streaming), ("osn", .streaming),
            ("spotify", .streaming), ("anghami", .streaming), ("disney", .streaming), ("youtube", .streaming),
            ("streaming", .streaming), ("icloud", .subscriptions), ("apple.com", .subscriptions), ("google", .subscriptions),
            ("microsoft", .subscriptions), ("chatgpt", .subscriptions), ("openai", .subscriptions), ("software", .subscriptions),
            ("subscription", .subscriptions), ("rent", .housingRent), ("ejari", .housingRent), ("housing", .housingRent),
            ("dewa", .utilities), ("addc", .utilities), ("sewa", .utilities), ("fewa", .utilities), ("empower", .utilities),
            ("electric", .utilities), ("water", .utilities), ("utilit", .utilities), ("gas bill", .utilities),
            ("etisalat", .utilities), ("e& ", .utilities), ("du ", .utilities), ("virgin mobile", .utilities), ("internet", .utilities),
            ("mobile", .utilities), ("telecom", .utilities), ("carrefour", .groceries), ("lulu", .groceries), ("spinneys", .groceries),
            ("waitrose", .groceries), ("union coop", .groceries), ("choithrams", .groceries), ("grocer", .groceries),
            ("supermarket", .groceries), ("instashop", .groceries), ("bar ", .barNightlife),
            ("lounge", .barNightlife), ("nightlife", .barNightlife), ("african + eastern", .barNightlife),
            ("restaurant", .dining), ("dining", .dining),
            ("cafe", .dining), ("coffee", .dining), ("starbucks", .dining), ("food", .dining), ("adnoc", .fuel), ("enoc", .fuel),
            ("eppco", .fuel), ("emarat", .fuel), ("petrol", .fuel), ("fuel", .fuel), ("salik", .carMaintenance), ("darb", .carMaintenance),
            ("parking", .carMaintenance), ("car wash", .carMaintenance), ("tyre", .carMaintenance), ("garage", .carMaintenance),
            ("automotive", .carMaintenance), ("nol card", .publicTransport), ("uber", .publicTransport), ("careem", .publicTransport),
            ("taxi", .publicTransport), ("metro", .publicTransport), ("transport", .publicTransport),
            ("h&m", .clothing), ("zara", .clothing), ("max fashion", .clothing), ("splash", .clothing), ("cloth", .clothing),
            ("amazon", .generalMerchandise), ("noon", .generalMerchandise), ("merchandise", .generalMerchandise),
            ("ikea", .generalMerchandise), ("home centre", .generalMerchandise), ("namshi", .shopping), ("mall", .shopping),
            ("shop", .shopping), ("retail", .shopping), ("cinema", .entertainment), ("vox", .entertainment), ("reel", .entertainment),
            ("entertain", .entertainment), ("pharma", .medical), ("aster", .medical), ("clinic", .medical), ("hospital", .medical),
            ("medical", .medical), ("health", .health), ("gym", .health), ("fitness", .health), ("sport", .health),
            ("wellness", .health), ("salon", .personalCare), ("barber", .personalCare), ("school", .education),
            ("education", .education), ("university", .education), ("nursery", .education),
            ("hotel", .travel), ("emirates", .travel), ("etihad", .travel), ("flydubai", .travel), ("airline", .travel),
            ("booking.com", .travel), ("travel", .travel), ("lodging", .travel),
            ("insur", .insurance), ("loan", .debt), ("debt", .debt), ("annual fee", .fees), ("interest", .fees),
            ("late fee", .fees), ("fee", .fees), ("donation", .gifts), ("zakat", .gifts), ("charity", .gifts), ("gift", .gifts),
        ]
        return table.first { l.contains($0.0) }?.1 ?? .other
    }
}

// MARK: - Payment accounts

enum AccountKind: String, Codable, CaseIterable, Identifiable {
    case creditCard, debitCard, bank, cash, wallet
    var id: String { rawValue }
    var title: String {
        switch self {
        case .creditCard: return "Credit card"
        case .debitCard: return "Debit card"
        case .bank: return "Bank account"
        case .cash: return "Cash"
        case .wallet: return "Wallet app"
        }
    }
    var symbol: String {
        switch self {
        case .creditCard, .debitCard: return "creditcard"
        case .bank: return "building.columns"
        case .cash: return "banknote"
        case .wallet: return "wallet.pass"
        }
    }
}

/// A card or account expenses are paid with, managed in Settings and synced like any record.
struct PaymentAccount: SyncRecord, Hashable {
    var id: UUID
    var householdID: HouseholdID
    var name: String
    var kind: AccountKind
    /// Last four digits, optional, only to tell cards apart.
    var last4: String
    var owner: MemberID?
    var updatedAt: Date
    var updatedBy: MemberID
    var isDeleted: Bool

    var displayName: String { last4.isEmpty ? name : "\(name) ··\(last4)" }
}

// MARK: - Savings goals

/// What a member wants to do with the money they save, asked during onboarding
/// ("What will you do with your saved money?"). Synced, so the household can cheer each other on.
struct SavingsGoal: SyncRecord, Hashable {
    var id: UUID
    var householdID: HouseholdID
    /// Whose goal it is. nil means a shared household goal.
    var owner: MemberID?
    var title: String
    var emoji: String
    /// Optional amount to reach, in the household currency.
    var target: Decimal?
    /// Month the goal started; savings are counted from here.
    var startMonth: String
    var updatedAt: Date
    var updatedBy: MemberID
    var isDeleted: Bool
}

/// Ready-made answers for the onboarding question. The first one is the developer's own.
enum GoalIdea: CaseIterable, Identifiable {
    case tresLeches, travel, emergency, home, gadget, family, investing, giving

    var id: String { title }
    var title: String {
        switch self {
        case .tresLeches: return "Pistachio tres leches"
        case .travel: return "A holiday"
        case .emergency: return "Emergency fund"
        case .home: return "A home of our own"
        case .gadget: return "A new gadget"
        case .family: return "Kids and family"
        case .investing: return "Investing"
        case .giving: return "Giving back"
        }
    }
    var emoji: String {
        switch self {
        case .tresLeches: return "🍰"
        case .travel: return "✈️"
        case .emergency: return "🛟"
        case .home: return "🏡"
        case .gadget: return "📱"
        case .family: return "👨‍👩‍👧"
        case .investing: return "📈"
        case .giving: return "🤲"
        }
    }
}

// MARK: - Settlements

/// A payment from one member to another that clears part of a month's balance.
/// It counts towards balances only once both people involved have confirmed it,
/// which normally happens on two different phones and reaches the other side by sync.
struct Settlement: SyncRecord, Hashable {
    var id: UUID
    var householdID: HouseholdID
    var monthKey: String
    var from: MemberID
    var to: MemberID
    var amount: Decimal
    var method: String
    var note: String
    var createdBy: MemberID
    var createdAt: Date
    /// Member id -> time they confirmed. Merged as a union during sync.
    var confirmations: [MemberID: Date]
    var updatedAt: Date
    var updatedBy: MemberID
    var isDeleted: Bool

    var isConfirmed: Bool { confirmations[from] != nil && confirmations[to] != nil }
    func needsConfirmation(from member: MemberID) -> Bool {
        (member == from || member == to) && confirmations[member] == nil
    }
}

// MARK: - Budgets

struct Budget: SyncRecord, Hashable {
    var id: UUID
    var householdID: HouseholdID
    var category: String
    var monthlyLimit: Decimal
    var updatedAt: Date
    var updatedBy: MemberID
    var isDeleted: Bool

    var categoryValue: ExpenseCategory { ExpenseCategory(stored: category) }
}

// MARK: - AI insights

struct Suggestion: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var title: String
    var detail: String
    var provider: String?
    var estimatedMonthlySaving: String?

    private enum CodingKeys: String, CodingKey { case title, detail, provider, estimatedMonthlySaving }

    init(title: String, detail: String, provider: String? = nil, estimatedMonthlySaving: String? = nil) {
        self.title = title
        self.detail = detail
        self.provider = provider
        self.estimatedMonthlySaving = estimatedMonthlySaving
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Suggestion"
        detail = (try? c.decode(String.self, forKey: .detail)) ?? ""
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        estimatedMonthlySaving = Suggestion.decodeLoose(c, .estimatedMonthlySaving)
    }

    private static func decodeLoose(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return s }
        if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return String(format: "%.0f", d) }
        return nil
    }
}

struct InsightReport: SyncRecord, Hashable {
    var id: UUID
    var householdID: HouseholdID
    var monthKey: String
    var model: String
    var summary: String
    var savings: [Suggestion]
    var cards: [Suggestion]
    var platforms: [Suggestion]
    var habits: [Suggestion]
    /// Added later: subscription audit and extra UAE tips. Optional so older reports still read.
    var subscriptions: [Suggestion]? = nil
    var tips: [Suggestion]? = nil
    var createdBy: MemberID
    var createdAt: Date
    var updatedAt: Date
    var updatedBy: MemberID
    var isDeleted: Bool
}

// MARK: - Whole ledger

/// Everything the app stores for one household. Persisted as a single JSON file
/// and also the payload of a sync.
struct LedgerSnapshot: Codable, Equatable {
    var household: Household
    var expenses: [Expense] = []
    var settlements: [Settlement] = []
    var budgets: [Budget] = []
    var insights: [InsightReport] = []
    var accounts: [PaymentAccount] = []
    var goals: [SavingsGoal] = []

    init(household: Household, expenses: [Expense] = [], settlements: [Settlement] = [],
         budgets: [Budget] = [], insights: [InsightReport] = [], accounts: [PaymentAccount] = [],
         goals: [SavingsGoal] = []) {
        self.household = household
        self.expenses = expenses
        self.settlements = settlements
        self.budgets = budgets
        self.insights = insights
        self.accounts = accounts
        self.goals = goals
    }

    private enum CodingKeys: String, CodingKey { case household, expenses, settlements, budgets, insights, accounts, goals }

    /// Lists missing from older files or sync bundles read as empty.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        household = try c.decode(Household.self, forKey: .household)
        expenses = try c.decodeIfPresent([Expense].self, forKey: .expenses) ?? []
        settlements = try c.decodeIfPresent([Settlement].self, forKey: .settlements) ?? []
        budgets = try c.decodeIfPresent([Budget].self, forKey: .budgets) ?? []
        insights = try c.decodeIfPresent([InsightReport].self, forKey: .insights) ?? []
        accounts = try c.decodeIfPresent([PaymentAccount].self, forKey: .accounts) ?? []
        goals = try c.decodeIfPresent([SavingsGoal].self, forKey: .goals) ?? []
    }
}

// MARK: - Month keys

enum MonthKey {
    static func from(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    static func date(_ key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))
    }

    static func offset(_ key: String, by months: Int, calendar: Calendar = .current) -> String {
        guard let d = date(key, calendar: calendar),
              let moved = calendar.date(byAdding: .month, value: months, to: d) else { return key }
        return from(moved, calendar: calendar)
    }

    static func title(_ key: String, calendar: Calendar = .current) -> String {
        guard let d = date(key, calendar: calendar) else { return key }
        let f = DateFormatter()
        f.calendar = calendar
        f.dateFormat = "MMMM yyyy"
        return f.string(from: d)
    }
}

// MARK: - Decimal helpers

extension Decimal {
    func rounded(_ scale: Int, _ mode: NSDecimalNumber.RoundingMode = .bankers) -> Decimal {
        var value = self
        var result = Decimal()
        NSDecimalRound(&result, &value, scale, mode)
        return result
    }

    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }

    var magnitudeValue: Decimal { self < 0 ? -self : self }
}
