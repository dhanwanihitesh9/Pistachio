import SwiftUI

/// Who owes whom for a month, and the settle-up flow:
/// 1. One member taps "Mark as settled" after paying (or being paid). Their phone records
///    their confirmation.
/// 2. They sync. The other member sees the settlement waiting and taps "Confirm".
/// 3. After the next sync both phones count it, and the month shows as settled.
struct SettleView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var month = MonthKey.from(Date())
    @State private var settling: Transfer?

    var body: some View {
        let balance = store.balance(for: month)
        let currency = store.currency
        // A payment already marked but not yet confirmed shouldn't be offered again.
        let open = balance.transfers.filter { t in !balance.pending.contains { $0.from == t.from && $0.to == t.to } }

        NavigationStack {
            List {
                Section {
                    SettleHeader(balance: balance, month: month, currency: currency)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section("Members") {
                    ForEach(store.members) { m in
                        let t = balance.members[m.id] ?? MemberMonthTotals()
                        HStack {
                            MemberBadge(member: m)
                            VStack(alignment: .leading) {
                                Text(store.name(m.id))
                                Text("Paid \(Money.format(t.paid, currency)) · Share \(Money.format(t.share, currency))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(netText(t.net, currency))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(t.net < -BalanceCalculator.tolerance ? Color.orange : (t.net > BalanceCalculator.tolerance ? Color.green : Color.secondary))
                        }
                    }
                }

                if !open.isEmpty {
                    Section {
                        ForEach(open) { transfer in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("\(store.name(transfer.from)) → \(store.name(transfer.to))")
                                    Spacer()
                                    Text(Money.format(transfer.amount, currency)).bold().monospacedDigit()
                                }
                                if transfer.from == store.me || transfer.to == store.me {
                                    Button {
                                        settling = transfer
                                    } label: {
                                        Label("Mark as settled", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                                    }
                                    .glassButton(prominent: true)
                                }
                            }
                        }
                    } header: {
                        Text("To settle")
                    } footer: {
                        Text("Mark it settled once the money has changed hands. The other person confirms on their phone after you sync.")
                    }
                }

                if !balance.pending.isEmpty {
                    Section("Waiting for confirmation") {
                        ForEach(balance.pending) { s in pendingRow(s, currency: currency) }
                    }
                }

                allTimeSection(currency: currency)

                if !balance.confirmed.isEmpty {
                    Section("Settled payments") {
                        ForEach(balance.confirmed) { s in
                            HStack {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                VStack(alignment: .leading) {
                                    Text("\(store.name(s.from)) paid \(store.objectName(s.to))")
                                    Text([s.method, s.note].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Money.format(s.amount, currency)).monospacedDigit()
                            }
                        }
                    }
                }

            }
            .navigationTitle("Settle up")
            .toolbar {
                MainToolbar(router: router, emoji: store.profile?.emoji ?? "🙂")
                MonthToolbar(month: $month)
            }
            .sheet(item: $settling) { t in SettlementSheet(transfer: t, month: month) }
            .sensoryFeedback(.success, trigger: balance.isSettled)
        }
    }

    /// Running balance across every month, like the web app's lifetime balance.
    @ViewBuilder
    private func allTimeSection(currency: String) -> some View {
        let nets = BalanceCalculator.allTime(expenses: store.snapshot?.expenses ?? [],
                                             settlements: store.snapshot?.settlements ?? [], members: store.members)
        if store.members.count > 1, nets.values.contains(where: { $0 != 0 }) {
            Section {
                ForEach(store.members) { m in
                    let net = nets[m.id] ?? 0
                    HStack {
                        Text("\(m.emoji) \(store.name(m.id))")
                        Spacer()
                        Text(netText(net, currency))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(net < -BalanceCalculator.tolerance ? Theme.negative : (net > BalanceCalculator.tolerance ? Theme.positive : Color.secondary))
                    }
                }
            } header: {
                Text("All time")
            } footer: {
                Text("Every month together, counting confirmed settlements. Useful if you settle less often than monthly.")
            }
        }
    }

    private func netText(_ net: Decimal, _ currency: String) -> String {
        if net > BalanceCalculator.tolerance { return "gets \(Money.format(net, currency))" }
        if net < -BalanceCalculator.tolerance { return "owes \(Money.format(-net, currency))" }
        return "square"
    }

    @ViewBuilder
    private func pendingRow(_ s: Settlement, currency: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(store.name(s.from)) paid \(store.objectName(s.to))")
                Spacer()
                Text(Money.format(s.amount, currency)).monospacedDigit()
            }
            let waitingOn = [s.from, s.to].filter { s.confirmations[$0] == nil }.map { store.name($0) }
            Text("Waiting on \(waitingOn.joined(separator: " and ")) · \(s.method)")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if s.needsConfirmation(from: store.me) {
                    Button("Confirm", systemImage: "checkmark") { store.confirm(s) }
                        .glassButton(prominent: true)
                }
                if s.createdBy == store.me {
                    Button("Withdraw", role: .destructive) { store.withdraw(s) }
                        .glassButton()
                }
            }
        }
    }
}

private struct SettlementSheet: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var transfer: Transfer
    var month: String
    @State private var method = "Bank transfer"
    @State private var note = ""
    private let methods = ["Bank transfer", "Cash", "Card", "Wallet app", "Other"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("From", value: store.name(transfer.from))
                    LabeledContent("To", value: store.name(transfer.to))
                    LabeledContent("Amount", value: Money.format(transfer.amount, store.currency))
                    LabeledContent("Month", value: MonthKey.title(month))
                }
                Section {
                    Picker("Paid by", selection: $method) {
                        ForEach(methods, id: \.self) { Text($0) }
                    }
                    TextField("Note (optional)", text: $note)
                } footer: {
                    Text("Your confirmation is saved now. \(store.name(transfer.from == store.me ? transfer.to : transfer.from)) confirms on their phone after you sync, and then the month counts as settled.")
                }
            }
            .navigationTitle("Mark as settled")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.proposeSettlement(transfer, month: month, method: method, note: note)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Big status at the top of Settle up: settled, waiting, or how much is open.
private struct SettleHeader: View {
    @Environment(LedgerStore.self) private var store
    var balance: MonthBalance
    var month: String
    var currency: String

    var body: some View {
        let net = balance.net(for: store.me)
        VStack(spacing: 10) {
            Image(systemName: symbol(net))
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(color(net))
                .symbolEffect(.bounce, value: balance.isSettled)
            Text(headline(net))
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            if !balance.isSettled && abs(net.doubleValue) > 0.01 {
                AmountText(amount: net.magnitudeValue, currency: currency)
                    .foregroundStyle(color(net))
            }
            Text(MonthKey.title(month)).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .accessibilityElement(children: .combine)
    }

    private func symbol(_ net: Decimal) -> String {
        if balance.expenseCount == 0 { return "tray" }
        if balance.isSettled { return "checkmark.seal.fill" }
        if !balance.pending.isEmpty && balance.transfers.isEmpty { return "hourglass" }
        return net < 0 ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill"
    }

    private func color(_ net: Decimal) -> Color {
        if balance.isSettled { return .green }
        return net < 0 ? Theme.negative : Theme.positive
    }

    private func headline(_ net: Decimal) -> String {
        if balance.expenseCount == 0 { return "No expenses this month" }
        if balance.isSettled { return "All settled" }
        if net < -BalanceCalculator.tolerance { return "You owe" }
        if net > BalanceCalculator.tolerance { return "You're owed" }
        return balance.pending.isEmpty ? "You're square" : "Waiting for confirmation"
    }
}
