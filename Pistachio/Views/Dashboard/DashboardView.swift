import Charts
import SwiftUI

/// Home: the web dashboard's order (KPIs, donut, month comparison, top merchants, recurring,
/// spend by card, transactions) on top of the iOS hero and settle-up status.
/// Every number groups expenses by their transaction date.
struct DashboardView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var month: String?
    @State private var angleSelection: Double?

    private var currentMonth: String { month ?? DashboardStats.defaultMonth(store.expenses) }

    var body: some View {
        let month = currentMonth
        let all = store.expenses
        let items = store.expenses(in: month)
        let balance = store.balance(for: month)
        let currency = store.currency

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HeroCard(balance: balance, change: DashboardStats.change(all, month: month), currency: currency, month: month)

                    metrics(all, items: items, balance: balance, currency: currency, month: month)

                    if let goal = store.myGoal {
                        GoalCard(goal: goal)
                    }

                    if items.isEmpty {
                        EmptyState(title: "No expenses in \(MonthKey.title(month))", symbol: "tray",
                                   message: "Add one by hand, or import a card statement and let AI fill in the details.")
                            .card()
                    } else {
                        categoryCard(items, currency: currency, month: month)
                    }
                    trendCard(currency: currency, month: month)
                    if !items.isEmpty {
                        merchantsCard(all, currency: currency, month: month)
                        recurringCard(all, currency: currency, month: month)
                        accountsCard(all, total: balance.total, currency: currency, month: month)
                    }
                    budgetCard(items, currency: currency, month: month)
                    if !items.isEmpty {
                        recentCard(items, month: month)
                        reportCard(month: month)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(store.household?.name ?? "Home")
            .toolbar {
                MainToolbar(router: router, emoji: store.profile?.emoji ?? "🙂")
                MonthToolbar(month: Binding(get: { currentMonth }, set: { self.month = $0 }))
            }
        }
    }

    // MARK: KPI tiles

    private func metrics(_ all: [Expense], items: [Expense], balance: MonthBalance, currency: String, month: String) -> some View {
        let top = DashboardStats.topCategory(all, month: month)
        let mine = balance.members[store.me] ?? MemberMonthTotals()
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                MetricTile(title: "Top category", value: top?.0.title ?? "–",
                           caption: top.map { Money.format($0.1, currency) }, symbol: top?.0.symbol ?? "chart.pie",
                           tint: top?.0.color ?? .accentColor)
                MetricTile(title: "Transactions", value: "\(items.count)",
                           caption: "\(items.filter(\.isShared).count) shared", symbol: "number", tint: .orange)
            }
            GridRow {
                MetricTile(title: "Your share", value: Money.format(mine.share, currency),
                           caption: "You paid \(Money.format(mine.paid, currency))", symbol: "person.fill")
                MetricTile(title: "Personal", value: Money.format(personal(items), currency),
                           caption: "Only you carry", symbol: "lock.fill", tint: .indigo)
            }
        }
    }

    private func personal(_ items: [Expense]) -> Decimal {
        items.filter { !$0.isShared && $0.paidBy == store.me }.reduce(Decimal(0)) { $0 + $1.amount }
    }

    // MARK: Category donut

    private func categoryCard(_ items: [Expense], currency: String, month: String) -> some View {
        let slices = LocalInsights.categoryTotals(items, month: month)
            .map { CategorySlice(category: $0.key, amount: $0.value) }
            .sorted { $0.amount > $1.amount }
        let total = slices.reduce(Decimal(0)) { $0 + $1.amount }
        let focused = angleSelection.flatMap { category(at: $0, in: slices) }

        return VStack(alignment: .leading, spacing: 16) {
            SectionTitle(title: "Spending by category")
            Chart(slices) { slice in
                SectorMark(
                    angle: .value("Amount", slice.amount.doubleValue),
                    innerRadius: .ratio(0.64),
                    outerRadius: .ratio(focused == nil || focused?.id == slice.id ? 1 : 0.92),
                    angularInset: 2)
                .cornerRadius(5)
                .foregroundStyle(slice.category.color)
                .accessibilityLabel(slice.category.title)
                .accessibilityValue(Money.format(slice.amount, currency))
            }
            .chartAngleSelection(value: $angleSelection)
            .chartBackground { _ in
                VStack(spacing: 2) {
                    Text(focused?.category.title ?? "Total").font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Text(Money.short(focused?.amount ?? total, currency))
                        .font(.title2.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: 120)
            }
            .frame(height: 220)
            .animation(.snappy, value: focused?.id)

            VStack(spacing: 4) {
                ForEach(slices) { slice in
                    Button {
                        var filter = ExpenseFilter()
                        filter.category = slice.category
                        router.showActivity(month: month, filter: filter)
                    } label: {
                        HStack(spacing: 10) {
                            CategoryIcon(category: slice.category, size: 30)
                            Text(slice.category.title).lineLimit(1)
                            Spacer()
                            Text(percent(slice.amount, of: total)).foregroundStyle(.secondary).monospacedDigit()
                            Text(Money.format(slice.amount, currency))
                                .fontDesign(.rounded).monospacedDigit()
                                .frame(minWidth: 90, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows these expenses in Activity")
                }
            }
        }
        .card()
    }

    private func category(at value: Double, in slices: [CategorySlice]) -> CategorySlice? {
        var running = 0.0
        for s in slices {
            running += s.amount.doubleValue
            if value <= running { return s }
        }
        return nil
    }

    private func percent(_ part: Decimal, of total: Decimal) -> String {
        guard total > 0 else { return "" }
        return (part / total).doubleValue.formatted(.percent.precision(.fractionLength(0)))
    }

    // MARK: Month comparison

    private func trendCard(currency: String, month: String) -> some View {
        let months = (0..<6).reversed().map { MonthKey.offset(month, by: -$0) }
        let data = months.map { key in
            MonthPoint(month: key, total: DashboardStats.total(store.expenses, month: key).doubleValue)
        }
        let withData = data.filter { $0.total > 0 }
        let average = withData.map(\.total).reduce(0, +) / Double(max(1, withData.count))
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Month comparison", trailing: average > 0 ? "avg \(Money.short(Decimal(average), currency))" : nil)
            Chart {
                ForEach(data) { item in
                    BarMark(x: .value("Month", item.shortLabel), y: .value("Spend", item.total), width: .ratio(0.55))
                        .cornerRadius(6)
                        .foregroundStyle(item.month == month ? Color.accentColor : Color.accentColor.opacity(0.3))
                }
                if average > 0 {
                    RuleMark(y: .value("Average", average))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(.secondary)
                }
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 170)
        }
        .card()
    }

    // MARK: Merchants

    private func merchantsCard(_ all: [Expense], currency: String, month: String) -> some View {
        let top = DashboardStats.topMerchants(all, month: month)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Top merchants")
            if let first = top.first {
                Button { showMerchant(first.merchant, month: month) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "crown.fill")
                            .font(.title3).foregroundStyle(.yellow)
                            .frame(width: 44, height: 44)
                            .background(Color.yellow.opacity(0.15), in: .rect(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(first.merchant).font(.headline).lineLimit(1)
                            Text("\(first.count) payment\(first.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Money.format(first.total, currency))
                            .font(.title3.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .layoutPriority(1)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            ForEach(Array(top.dropFirst().enumerated()), id: \.element.id) { index, m in
                Button { showMerchant(m.merchant, month: month) } label: {
                    HStack(spacing: 12) {
                        Text("\(index + 2)")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(width: 24)
                        Text(m.merchant).lineLimit(1)
                        Spacer()
                        Text("×\(m.count)").font(.caption).foregroundStyle(.secondary)
                        Text(Money.format(m.total, currency)).fontDesign(.rounded).monospacedDigit()
                    }
                    .font(.subheadline)
                    .frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }

    private func showMerchant(_ merchant: String, month: String) {
        var filter = ExpenseFilter()
        filter.text = merchant
        router.showActivity(month: month, filter: filter)
    }

    // MARK: Recurring

    @ViewBuilder
    private func recurringCard(_ all: [Expense], currency: String, month: String) -> some View {
        let recurring = DashboardStats.recurringThisMonth(all, month: month)
        if !recurring.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "Recurring this month", trailing: "\(recurring.count)")
                ForEach(recurring.prefix(6)) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.merchant).lineLimit(1)
                            Text("\(r.count) charges · avg \(Money.format(r.average, currency))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Money.format(r.total, currency)).fontDesign(.rounded).monospacedDigit()
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
        }
    }

    // MARK: Cards

    private func accountsCard(_ all: [Expense], total: Decimal, currency: String, month: String) -> some View {
        let stats = DashboardStats.byAccount(all, month: month)
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Spending by card")
            ForEach(stats) { stat in
                let ratio = total > 0 ? (stat.total / total).doubleValue : 0
                Button {
                    var filter = ExpenseFilter()
                    filter.account = .some(stat.accountID)
                    router.showActivity(month: month, filter: filter)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: store.account(stat.accountID)?.kind.symbol ?? "questionmark.circle")
                                .foregroundStyle(Color.account(store.accountIndex(stat.accountID)))
                                .frame(width: 24)
                            Text(store.accountName(stat.accountID)).lineLimit(1)
                            Spacer()
                            Text(ratio.formatted(.percent.precision(.fractionLength(0))))
                                .foregroundStyle(.secondary).monospacedDigit()
                            Text(Money.format(stat.total, currency)).fontDesign(.rounded).monospacedDigit()
                        }
                        .font(.subheadline)
                        ProgressView(value: ratio)
                            .tint(Color.account(store.accountIndex(stat.accountID)))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            if store.accounts.isEmpty {
                Button {
                    router.sheet = .settings
                } label: {
                    Label("Add your cards in Settings to see spending per card", systemImage: "creditcard")
                        .font(.footnote)
                }
            }
        }
        .card()
    }

    // MARK: Budgets

    @ViewBuilder
    private func budgetCard(_ items: [Expense], currency: String, month: String) -> some View {
        let budgets = store.budgets
        if !budgets.isEmpty {
            let totals = LocalInsights.categoryTotals(items, month: month)
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(title: "Budgets")
                ForEach(budgets) { b in
                    BudgetRow(budget: b, spent: totals[b.categoryValue] ?? 0, currency: currency)
                }
            }
            .card()
        }
    }

    // MARK: Recent and report

    private func recentCard(_ items: [Expense], month: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(title: "Recent")
                Button("See all") { router.showActivity(month: month, filter: ExpenseFilter()) }
                    .font(.subheadline)
            }
            ForEach(items.prefix(5)) { e in
                ExpenseRow(expense: e)
            }
        }
        .card()
    }

    private func reportCard(month: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.richtext")
                .font(.title2).foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text("Monthly report").font(.headline)
                Text("PDF with categories, cards, member shares, who owes whom and AI advice.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            ShareFileButton(title: "Share", systemImage: "square.and.arrow.up", labelStyle: .iconOnly) {
                try ReportPDF.make(store: store, month: month)
            }
            .glassButton()
        }
        .card()
    }
}

// MARK: - Hero

/// Total spend with the change against last month, plus the settle-up status, on the brand
/// gradient. The quick actions float over that rich backdrop, which is where Liquid Glass belongs.
private struct HeroCard: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppRouter.self) private var router
    var balance: MonthBalance
    var change: DashboardStats.MonthChange
    var currency: String
    var month: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Total spend · \(MonthKey.title(month))")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    AmountText(amount: balance.total, currency: currency, font: .system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    changeChip
                }
                status
            }

            HStack(spacing: 12) {
                quickAction("Add", "plus") { router.sheet = .addExpense }
                quickAction("Scan", "doc.text.viewfinder") { router.sheet = .importStatement }
                quickAction("Settle", "arrow.left.arrow.right") { router.selectedTab = .settle }
                quickAction("Sync", "arrow.triangle.2.circlepath") { router.sheet = .sync }
            }
            .glassGroup(spacing: 12)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { HeroBackground() }
        .clipShape(.rect(cornerRadius: 28))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 8)
    }

    @ViewBuilder
    private var changeChip: some View {
        if let pct = change.percent {
            // Spending more is shown in warm red, less in green, like the web dashboard.
            let up = pct > 0
            Label(abs(pct).formatted(.percent.precision(.fractionLength(0))),
                  systemImage: up ? "arrow.up.right" : "arrow.down.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background((up ? Color.red : Color.green).opacity(0.55), in: .capsule)
                .accessibilityLabel("\(up ? "Up" : "Down") \(abs(pct).formatted(.percent.precision(.fractionLength(0)))) on last month")
        }
    }

    @ViewBuilder
    private var status: some View {
        let net = balance.net(for: store.me)
        Group {
            if balance.isSettled {
                Label("All settled for this month", systemImage: "checkmark.seal.fill")
            } else if net < -BalanceCalculator.tolerance {
                let to = balance.owes(store.me).map { store.name($0.to) }.joined(separator: ", ")
                Label("You owe \(to) \(Money.format(-net, currency))", systemImage: "arrow.up.right.circle.fill")
            } else if net > BalanceCalculator.tolerance {
                let from = balance.owed(store.me).map { store.name($0.from) }.joined(separator: ", ")
                Label("\(from) owes you \(Money.format(net, currency))", systemImage: "arrow.down.left.circle.fill")
            } else {
                Label(balance.expenseCount == 0 ? "Nothing spent yet" : "You're square", systemImage: "equal.circle.fill")
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.18), in: .capsule)
    }

    private func quickAction(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                // A fixed icon box keeps the four labels on one baseline whatever the symbol's height.
                Image(systemName: symbol).font(.title3.weight(.semibold))
                    .frame(height: 24)
                Text(title).font(.caption.weight(.medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 60)
            .glassSurface(in: .rect(cornerRadius: 18), interactive: true)
        }
        .buttonStyle(.plain)
    }
}

private struct BudgetRow: View {
    var budget: Budget
    var spent: Decimal
    var currency: String

    var body: some View {
        let ratio = budget.monthlyLimit > 0 ? (spent / budget.monthlyLimit).doubleValue : 0
        let level = BudgetSuggester.level(spent: spent, limit: budget.monthlyLimit)
        let color: Color = level == .over ? .red : (level == .warning ? .orange : .green)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                CategoryIcon(category: budget.categoryValue, size: 28)
                Text(budget.categoryValue.title)
                Spacer()
                Text("\(Money.short(spent, currency)) / \(Money.short(budget.monthlyLimit, currency))")
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: min(ratio, 1)).tint(color)
            if level == .over {
                Text("Over by \(Money.format(spent - budget.monthlyLimit, currency))")
                    .font(.caption.weight(.medium)).foregroundStyle(.red)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct CategorySlice: Identifiable {
    var category: ExpenseCategory
    var amount: Decimal
    var id: String { category.rawValue }
}

struct MonthPoint: Identifiable {
    var month: String
    var total: Double
    var id: String { month }
    var shortLabel: String { String(MonthKey.title(month).prefix(3)) }
}
