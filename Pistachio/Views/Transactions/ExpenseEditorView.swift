import SwiftUI

struct ExpenseEditorView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var expense: Expense
    var isNew: Bool
    @State private var amountText = ""
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool

    init(expense: Expense, isNew: Bool) {
        _expense = State(initialValue: expense)
        self.isNew = isNew
        _amountText = State(initialValue: expense.amount == 0 ? "" : "\(expense.amount)")
    }

    var body: some View {
        let balance = store.balance(for: expense.monthKey)
        NavigationStack {
            Form {
                if !isNew && balance.isSettled {
                    Label("\(MonthKey.title(expense.monthKey)) is already settled. Changing this expense reopens the balance.",
                          systemImage: "lock")
                        .font(.footnote).foregroundStyle(.orange)
                }
                Section {
                    VStack(spacing: 6) {
                        CategoryIcon(category: expense.categoryValue, size: 52)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(expense.currency)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextField("0.00", text: $amountText)
                                .keyboardType(.decimalPad)
                                .font(.system(size: 44, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .multilineTextAlignment(.center)
                                .fixedSize()
                                .focused($amountFocused)
                                .accessibilityLabel("Amount in \(expense.currency)")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField("Merchant or description", text: $expense.merchant)
                        .textInputAutocapitalization(.words)
                    DatePicker("Date", selection: $expense.date, displayedComponents: .date)
                    CategoryPicker(category: $expense.category)
                }

                Section("Paid by") {
                    Picker("Paid by", selection: $expense.paidBy) {
                        ForEach(store.members) { m in Text("\(m.emoji) \(store.name(m.id))").tag(m.id) }
                    }
                    .pickerStyle(.segmented)
                    AccountPicker(selection: $expense.accountID)
                }

                Section("Split") {
                    SplitEditor(shares: $expense.shares, paidBy: expense.paidBy,
                                amount: parsedAmount, currency: expense.currency)
                }

                Section("Note") {
                    TextField("Optional", text: $expense.note, axis: .vertical)
                }

                if !isNew {
                    Section {
                        Button("Delete expense", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Added by \(store.name(expense.createdBy)) · \(expense.source == .statement ? "from \(expense.statementName ?? "a statement")" : "entered by hand")")
                    }
                }
            }
            .navigationTitle(isNew ? "New expense" : "Edit expense")
            .toolbarTitleDisplayMode(.inline)
            .onAppear { if isNew { amountFocused = true } }
            .onChange(of: expense.merchant) {
                // Suggest a category from the merchant name until the user picks one.
                if isNew, expense.categoryValue == .other {
                    let guess = ExpenseCategory.guess(expense.merchant)
                    if guess != .other { expense.category = guess.rawValue }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave)
                }
            }
            .confirmationDialog("Delete this expense?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.delete(expense)
                    dismiss()
                }
            } message: {
                Text("It will also be removed from the other members' phones at the next sync.")
            }
        }
    }

    private var parsedAmount: Decimal? {
        // Accept both "1,234.50" and a decimal comma such as "12,50".
        let text = amountText.contains(".")
            ? amountText.replacingOccurrences(of: ",", with: "")
            : amountText.replacingOccurrences(of: ",", with: ".")
        return StatementNumbers.parse(text)
    }

    private var canSave: Bool {
        guard let a = parsedAmount, a > 0 else { return false }
        return SplitMath.isValid(expense.shares)
    }

    private func save() {
        guard let amount = parsedAmount else { return }
        var e = expense
        e.amount = amount.magnitudeValue.rounded(2)
        e.merchant = e.merchant.trimmingCharacters(in: .whitespaces)
        e.shares = SplitMath.normalize(e.shares)
        store.save(e)
        dismiss()
    }
}
