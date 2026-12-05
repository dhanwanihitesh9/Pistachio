import SwiftUI

// MARK: - Formatting

enum Money {
    static func format(_ amount: Decimal, _ currency: String) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(2)))
    }

    static func short(_ amount: Decimal, _ currency: String) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(0)))
    }
}

// MARK: - Month selection (toolbar, so it picks up the system glass)

struct MonthToolbar: ToolbarContent {
    @Binding var month: String

    private var current: String { MonthKey.from(Date()) }
    private var recent: [String] { (0..<24).map { MonthKey.offset(current, by: -$0) } }

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Menu {
                Picker("Month", selection: $month) {
                    ForEach(recent, id: \.self) { Text(MonthKey.title($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(MonthKey.title(month)).font(.headline)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel("Month, \(MonthKey.title(month))")
            .accessibilityHint("Choose another month")
        }
    }
}

// MARK: - Metric tile (content layer)

struct MetricTile: View {
    var title: String
    var value: String
    var caption: String? = nil
    var symbol: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.footnote.weight(.medium))
                .foregroundStyle(tint)
            Text(value)
                .font(.title3.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let caption {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

struct MemberBadge: View {
    var member: Member?
    var size: CGFloat = 36

    var body: some View {
        Text(member?.emoji ?? "👤")
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(.fill.tertiary, in: .circle)
            .accessibilityLabel(member?.name ?? "Unknown member")
    }
}

// MARK: - Expense row

struct ExpenseRow: View {
    @Environment(LedgerStore.self) private var store
    var expense: Expense
    /// Shows each member's amount under the row, like the web app's "Show splits".
    var showSplits = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                CategoryIcon(category: expense.categoryValue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(expense.merchant.isEmpty ? expense.categoryValue.title : expense.merchant)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(Money.format(expense.amount, expense.currency))
                        .font(.body.weight(.semibold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                    if expense.isShared {
                        Text("you \(Money.format(expense.shareAmount(for: store.me), expense.currency))")
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Text("Personal")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.fill.tertiary, in: .capsule)
                    }
                }
            }
            if showSplits {
                HStack(spacing: 6) {
                    ForEach(store.members) { m in
                        let pct = expense.shares[m.id] ?? 0
                        Text("\(m.emoji) \(Money.format(expense.shareAmount(for: m.id), expense.currency)) · \(Int(pct.rounded()))%")
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.fill.tertiary, in: .capsule)
                    }
                }
                .padding(.leading, 52)
            }
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        let who = expense.paidBy == store.me ? "You paid" : "\(store.name(expense.paidBy)) paid"
        let date = expense.date.formatted(.dateTime.day().month(.abbreviated))
        var parts = [date, who]
        if let card = store.account(expense.accountID) { parts.append(card.displayName) }
        if expense.isShared && !showSplits { parts.append(SplitMath.label(expense.shares, members: store.members)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Card picker

struct AccountPicker: View {
    @Environment(LedgerStore.self) private var store
    var title = "Card or account"
    @Binding var selection: UUID?

    var body: some View {
        Picker(selection: $selection) {
            Text("Not set").tag(UUID?.none)
            ForEach(store.accounts) { a in
                Label(a.displayName, systemImage: a.kind.symbol).tag(UUID?.some(a.id))
            }
        } label: {
            Label(title, systemImage: "creditcard")
        }
    }
}

// MARK: - Split editor

/// Edits per-member percentages. A proportional bar shows the split at a glance; changing one
/// member's slider, − / + or typed percentage rebalances the others so the total always stays at 100.
/// The slider and stepper move in whole percents; a typed share can have up to 2 decimals.
struct SplitEditor: View {
    @Environment(LedgerStore.self) private var store
    @Binding var shares: [MemberID: Double]
    var paidBy: MemberID
    var amount: Decimal? = nil
    var currency: String = ""

    private let palette: [Color] = [.green, .orange, .indigo, .pink, .teal, .blue]
    @FocusState private var focusedMember: MemberID?

    var body: some View {
        let members = store.members
        VStack(alignment: .leading, spacing: 14) {
            splitBar(members)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    preset("Household", "house") { store.household?.effectiveDefaultSplit ?? [:] }
                    preset("Equal", "equal") { SplitMath.equal(members.map(\.id)) }
                    preset("Only payer", "person") { SplitMath.solely(paidBy, among: members.map(\.id)) }
                    ForEach(members.filter { $0.id != paidBy }) { m in
                        preset("All \(store.name(m.id))", "arrow.right") { SplitMath.solely(m.id, among: members.map(\.id)) }
                    }
                }
            }
            .scrollClipDisabled()

            ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Circle().fill(palette[index % palette.count]).frame(width: 10, height: 10)
                        Text("\(member.emoji) \(store.name(member.id))")
                        Spacer()
                        if let amount, amount > 0 {
                            Text(Money.format((amount * Decimal(shares[member.id] ?? 0) / 100).rounded(2), currency))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        PercentField(
                            value: binding(for: member.id, among: members.map(\.id), wholePercent: false),
                            member: member.id,
                            focused: $focusedMember,
                            label: "\(member.name)'s share"
                        )
                    }
                    HStack(spacing: 12) {
                        // 1% steps: drag for big moves, use − / + to land on an exact whole percent.
                        Slider(value: binding(for: member.id, among: members.map(\.id)), in: 0...100, step: 1)
                            .tint(palette[index % palette.count])
                            .accessibilityLabel("\(member.name)'s share")
                            .accessibilityValue("\(SplitMath.percentText(shares[member.id] ?? 0)) percent")
                        Stepper("\(member.name)'s share", value: binding(for: member.id, among: members.map(\.id)), in: 0...100, step: 1)
                            .labelsHidden()
                            .fixedSize()
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: shares)
        .toolbar {
            if focusedMember != nil {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedMember = nil }
                }
            }
        }
    }

    private func splitBar(_ members: [Member]) -> some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, m in
                    let pct = max(0, shares[m.id] ?? 0) / 100
                    palette[index % palette.count]
                        .frame(width: max(0, geo.size.width * pct - 2))
                }
            }
        }
        .frame(height: 10)
        .clipShape(.capsule)
        .background(.fill.tertiary, in: .capsule)
        .animation(.snappy, value: shares)
        .accessibilityHidden(true)
    }

    private func preset(_ title: String, _ symbol: String, _ make: @escaping () -> [MemberID: Double]) -> some View {
        Button {
            withAnimation(.snappy) { shares = make() }
        } label: {
            Label(title, systemImage: symbol).font(.subheadline)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
    }

    /// `wholePercent` snaps the edited share to a whole number (slider, stepper); typed values keep 2 decimals.
    private func binding(for id: MemberID, among ids: [MemberID], wholePercent: Bool = true) -> Binding<Double> {
        Binding(
            get: { shares[id] ?? 0 },
            set: { raw in
                let value = wholePercent ? raw.rounded() : raw
                shares = SplitMath.rebalance(shares, setting: id, to: value, among: ids)
            })
    }
}

/// A share typed as a number with up to 2 decimals. It applies when editing ends (Done, or moving
/// to another field), so the other members don't rebalance on every keystroke.
private struct PercentField: View {
    @Binding var value: Double
    var member: MemberID
    var focused: FocusState<MemberID?>.Binding
    var label: String
    @State private var text = ""

    var body: some View {
        HStack(spacing: 1) {
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.body.weight(.semibold)).monospacedDigit()
                .frame(width: 62)
                .focused(focused, equals: member)
                .accessibilityLabel(label)
                .onSubmit(commit)
            Text("%").font(.body.weight(.semibold))
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(.fill.tertiary, in: .rect(cornerRadius: 8))
        .onAppear { text = SplitMath.percentText(value) }
        .onChange(of: value) { _, new in
            if focused.wrappedValue != member { text = SplitMath.percentText(new) }
        }
        .onChange(of: focused.wrappedValue) { old, new in
            if old == member && new != member { commit() }
        }
    }

    private func commit() {
        if let typed = SplitMath.parsePercent(text), abs(typed - value) >= 0.005 {
            value = typed
        }
        text = SplitMath.percentText(value)
    }
}

// MARK: - Category picker

struct CategoryPicker: View {
    @Binding var category: String

    var body: some View {
        Picker(selection: $category) {
            ForEach(ExpenseCategory.allCases) { c in
                Label(c.title, systemImage: c.symbol).tag(c.rawValue)
            }
        } label: {
            Label("Category", systemImage: ExpenseCategory(stored: category).symbol)
        }
        .pickerStyle(.navigationLink)
    }
}

// MARK: - Empty state

struct EmptyState: View {
    var title: String
    var symbol: String
    var message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        }
    }
}

// MARK: - Share a file made on demand

struct ShareFileButton: View {
    enum Style { case titleAndIcon, iconOnly }

    var title: String
    var systemImage: String
    var labelStyle: Style = .titleAndIcon
    var make: () throws -> URL
    @State private var url: URL?
    @State private var error: String?

    var body: some View {
        Button {
            do { url = try make() } catch { self.error = error.localizedDescription }
        } label: {
            if labelStyle == .iconOnly {
                Label(title, systemImage: systemImage).labelStyle(.iconOnly)
            } else {
                Label(title, systemImage: systemImage)
            }
        }
        .sheet(item: Binding(get: { url.map(IdentifiedURL.init) }, set: { url = $0?.url })) { item in
            ActivityView(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .alert("Couldn't create the file", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}

struct IdentifiedURL: Identifiable {
    var url: URL
    var id: URL { url }
}

struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
