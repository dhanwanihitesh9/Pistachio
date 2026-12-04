import SwiftUI

struct TransactionsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var month = MonthKey.from(Date())
    @State private var filter = ExpenseFilter()
    @State private var editing: Expense?
    @State private var deleted = 0
    @AppStorage("activity.showSplits") private var showSplits = false

    var body: some View {
        let all = store.expenses(in: month)
        let items = all.filter(filter.matches)
        let balance = store.balance(for: month)

        NavigationStack {
            List {
                Section {
                    OwesSummary(balance: balance)
                } header: {
                    Text("Who owes whom")
                }

                Section {
                    FilterBar(filter: $filter, showSplits: $showSplits)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                if items.isEmpty {
                    EmptyState(title: "Nothing here", symbol: "tray",
                               message: all.isEmpty ? "No expenses in \(MonthKey.title(month)) yet." : "No expenses match these filters.")
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(DayGroup.group(items)) { group in
                        Section {
                            ForEach(group.items) { e in
                                Button { editing = e } label: { ExpenseRow(expense: e, showSplits: showSplits) }
                                    .buttonStyle(.plain)
                                    .swipeActions {
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            store.delete(e)
                                            deleted += 1
                                        }
                                    }
                                    .contextMenu {
                                        Button("Edit", systemImage: "pencil") { editing = e }
                                        Button("Delete", systemImage: "trash", role: .destructive) { store.delete(e) }
                                    }
                            }
                        } header: {
                            HStack {
                                Text(group.day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                                Spacer()
                                Text(Money.format(group.total, store.currency)).monospacedDigit()
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $filter.text, prompt: "Merchant, category, note or amount")
            .safeAreaInset(edge: .bottom) {
                if filter.isActive || !items.isEmpty {
                    FilteredTotal(count: items.count, total: ExpenseFilter.total(items), currency: store.currency,
                                  isFiltered: filter.isActive)
                }
            }
            .navigationTitle("Activity")
            .toolbar {
                MainToolbar(router: router, emoji: store.profile?.emoji ?? "🙂")
                MonthToolbar(month: $month)
            }
            .sheet(item: $editing) { e in ExpenseEditorView(expense: e, isNew: false) }
            .sensoryFeedback(.success, trigger: deleted)
            .onAppear(perform: applyRequest)
            .onChange(of: router.activityRequest) { applyRequest() }
        }
    }

    /// Picks up a filter sent from the dashboard (a category, card or merchant tap).
    private func applyRequest() {
        guard let request = router.activityRequest else { return }
        month = request.month
        filter = request.filter
        router.activityRequest = nil
    }
}

/// Count and total of what's on screen, like the web app's table footer.
private struct FilteredTotal: View {
    var count: Int
    var total: Decimal
    var currency: String
    var isFiltered: Bool

    var body: some View {
        HStack {
            Text("\(count) \(isFiltered ? "matching" : "expenses")")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(Money.format(total, currency))
                .font(.headline).fontDesign(.rounded).monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy, value: total)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassSurface(in: .capsule)
        .padding(.horizontal)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Category, card, payer and type filters as menus in a horizontal row.
struct FilterBar: View {
    @Environment(LedgerStore.self) private var store
    @Binding var filter: ExpenseFilter
    @Binding var showSplits: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Type", selection: $filter.kind) {
                        ForEach(ExpenseFilter.Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    chip(filter.kind == .all ? "Type" : filter.kind.rawValue, "line.3.horizontal.decrease", active: filter.kind != .all)
                }

                Menu {
                    Picker("Category", selection: $filter.category) {
                        Text("All categories").tag(ExpenseCategory?.none)
                        ForEach(ExpenseCategory.allCases) { c in
                            Label(c.title, systemImage: c.symbol).tag(ExpenseCategory?.some(c))
                        }
                    }
                } label: {
                    chip(filter.category?.title ?? "Category", filter.category?.symbol ?? "square.grid.2x2", active: filter.category != nil)
                }

                Menu {
                    Picker("Card", selection: $filter.account) {
                        Text("All cards").tag(UUID??.none)
                        Text("No card set").tag(UUID??.some(nil))
                        ForEach(store.accounts) { a in
                            Label(a.displayName, systemImage: a.kind.symbol).tag(UUID??.some(a.id))
                        }
                    }
                } label: {
                    chip(filter.account.map { store.accountName($0) } ?? "Card", "creditcard", active: filter.account != nil)
                }

                Menu {
                    Picker("Paid by", selection: $filter.paidBy) {
                        Text("Anyone").tag(MemberID?.none)
                        ForEach(store.members) { m in
                            Text("\(m.emoji) \(store.name(m.id))").tag(MemberID?.some(m.id))
                        }
                    }
                } label: {
                    chip(filter.paidBy.map { "\(store.name($0)) paid" } ?? "Paid by", "person", active: filter.paidBy != nil)
                }

                Button {
                    withAnimation(.snappy) { showSplits.toggle() }
                } label: {
                    chip("Splits", "chart.pie", active: showSplits)
                }
                .accessibilityLabel(showSplits ? "Hide each member's amount" : "Show each member's amount")

                if filter.isActive {
                    Button {
                        withAnimation(.snappy) { filter = ExpenseFilter() }
                    } label: {
                        chip("Clear", "xmark", active: false)
                    }
                }
            }
            .padding(.horizontal)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, _ symbol: String, active: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(active ? .semibold : .regular))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .foregroundStyle(active ? Color.white : Color.primary)
            .background(active ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: .capsule)
            .contentShape(.capsule)
    }
}

struct DayGroup: Identifiable {
    var day: Date
    var items: [Expense]
    var id: Date { day }
    var total: Decimal { items.reduce(0) { $0 + $1.amount } }

    static func group(_ items: [Expense]) -> [DayGroup] {
        Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
            .sorted { $0.key > $1.key }
            .map { DayGroup(day: $0.key, items: $0.value) }
    }
}

/// "You owe Sara AED 420" style lines for one month.
struct OwesSummary: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppRouter.self) private var router
    var balance: MonthBalance

    var body: some View {
        if balance.expenseCount == 0 {
            Text("No shared spending yet.").foregroundStyle(.secondary)
        } else if balance.isSettled {
            Label("Settled. Everyone is square this month.", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        } else {
            ForEach(balance.transfers) { t in
                HStack(spacing: 12) {
                    MemberBadge(member: store.household?.member(t.from), size: 30)
                    Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    MemberBadge(member: store.household?.member(t.to), size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(store.name(t.from)) \(t.from == store.me ? "owe" : "owes") \(store.objectName(t.to))")
                            .font(.subheadline)
                    }
                    Spacer()
                    Text(Money.format(t.amount, store.currency))
                        .font(.body.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
                        .foregroundStyle(t.from == store.me ? Theme.negative : .primary)
                }
                .accessibilityElement(children: .combine)
            }
            Button {
                router.selectedTab = .settle
            } label: {
                Label(balance.pending.isEmpty ? "Settle up" : "\(balance.pending.count) waiting for confirmation",
                      systemImage: balance.pending.isEmpty ? "arrow.left.arrow.right" : "hourglass")
            }
        }
    }
}

/// Search across every month. On iOS 26 this lives in the tab bar's search tab.
struct SearchView: View {
    @Environment(LedgerStore.self) private var store
    @State private var query = ""
    @State private var editing: Expense?

    var body: some View {
        let results = search()
        NavigationStack {
            List {
                if query.isEmpty {
                    Section("Categories") {
                        ForEach(ExpenseCategory.allCases) { c in
                            Button { query = c.title } label: {
                                HStack { CategoryIcon(category: c, size: 30); Text(c.title) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    Section("\(results.count) results · \(Money.format(results.reduce(0) { $0 + $1.amount }, store.currency))") {
                        ForEach(results) { e in
                            Button { editing = e } label: { ExpenseRow(expense: e) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Merchant, category, note or amount")
            .sheet(item: $editing) { e in ExpenseEditorView(expense: e, isNew: false) }
        }
    }

    private func search() -> [Expense] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let filter = ExpenseFilter(text: query)
        return store.expenses.filter(filter.matches).sorted { $0.date > $1.date }
    }
}
