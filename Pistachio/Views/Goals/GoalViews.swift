import SwiftUI

/// Home card for "What will you do with your saved money?". Saved money is spending below
/// your usual month (see `SavingsProgress`), counted from the month the goal started.
struct GoalCard: View {
    @Environment(LedgerStore.self) private var store
    var goal: SavingsGoal

    var body: some View {
        let currency = store.currency
        let now = MonthKey.from(Date())
        let progress = SavingsProgress.progress(for: goal, expenses: store.snapshot?.expenses ?? [], now: now)
        let fraction = progress.fraction(of: goal.target)
        let slices = SavingsProgress.slices(progress.saved)

        NavigationLink { GoalsView() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(goal.emoji)
                        .font(.system(size: 30))
                        .frame(width: 52, height: 52)
                        .background(Theme.pistachio.opacity(0.25), in: .rect(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.owner == nil ? "Household goal" : "Saving for")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(goal.title).font(.headline).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }

                HStack(alignment: .firstTextBaseline) {
                    AmountText(amount: progress.saved, currency: currency,
                               font: .system(size: 28, weight: .bold, design: .rounded))
                    Text("saved").foregroundStyle(.secondary)
                    Spacer()
                    if let target = goal.target {
                        Text("of \(Money.short(target, currency))").font(.subheadline).foregroundStyle(.secondary)
                    }
                }

                if let fraction {
                    ProgressView(value: fraction)
                        .tint(Theme.pistachio)
                        .accessibilityLabel("\(Int(fraction * 100)) percent of target")
                }

                Text(statusLine(progress.current, currency: currency))
                    .font(.footnote).foregroundStyle(.secondary)
                if slices > 0 {
                    Label("That's about \(slices) pistachio tres leches \(slices == 1 ? "slice" : "slices")",
                          systemImage: "birthday.cake")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.pistachio)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .card()
        .sensoryFeedback(.success, trigger: fraction == 1)
    }

    private func statusLine(_ current: SavingsProgress.MonthResult, currency: String) -> String {
        guard let usual = current.usual else {
            return "Savings start counting once there's a full month to compare with."
        }
        let left = usual - current.spent
        if left > 0 {
            return "This month you've spent \(Money.format(current.spent, currency)) of your usual \(Money.format(usual, currency)). Keep \(Money.format(left, currency)) unspent to bank it."
        }
        return "This month is already \(Money.format(-left, currency)) over your usual \(Money.format(usual, currency))."
    }
}

/// Everyone's goals. Your own are editable; members' goals arrive by sync.
struct GoalsView: View {
    @Environment(LedgerStore.self) private var store
    @State private var editing: SavingsGoal?

    var body: some View {
        let now = MonthKey.from(Date())
        List {
            Section {
                ForEach(store.goals) { g in
                    let p = SavingsProgress.progress(for: g, expenses: store.snapshot?.expenses ?? [], now: now)
                    Button { editing = g } label: {
                        HStack(spacing: 12) {
                            Text(g.emoji).font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title)
                                Text(owner(g)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(Money.format(p.saved, store.currency)).monospacedDigit()
                                if let target = g.target {
                                    Text("of \(Money.short(target, store.currency))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canEdit(g))
                    .swipeActions {
                        if canEdit(g) {
                            Button("Delete", systemImage: "trash", role: .destructive) { store.delete(g) }
                        }
                    }
                }
                Button {
                    editing = store.newGoal()
                } label: {
                    Label("Add a goal", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("What will you do with your saved money?")
            } footer: {
                Text("Each finished month, whatever you spend below your usual (the average of the three months before) counts as saved. Personal goals use your share of shared expenses plus your own; household goals use the household total.")
            }
        }
        .navigationTitle("Savings goals")
        .sheet(item: $editing) { GoalEditor(goal: $0) }
    }

    private func canEdit(_ g: SavingsGoal) -> Bool { g.owner == nil || g.owner == store.me }

    private func owner(_ g: SavingsGoal) -> String {
        guard let o = g.owner else { return "Household · since \(MonthKey.title(g.startMonth))" }
        return "\(store.name(o)) · since \(MonthKey.title(g.startMonth))"
    }
}

private struct GoalEditor: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var goal: SavingsGoal
    @State private var target: String

    init(goal: SavingsGoal) {
        _goal = State(initialValue: goal)
        _target = State(initialValue: goal.target.map { "\($0)" } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(GoalIdea.allCases) { idea in
                                Button("\(idea.emoji) \(idea.title)") {
                                    goal.title = idea.title
                                    goal.emoji = idea.emoji
                                }
                                .font(.subheadline)
                                .buttonStyle(.bordered)
                                .tint(goal.title == idea.title ? Theme.pistachio : Color.secondary)
                            }
                        }
                    }
                    TextField("Goal", text: $goal.title)
                    TextField("Emoji", text: $goal.emoji)
                        .onChange(of: goal.emoji) { goal.emoji = String(goal.emoji.prefix(1)) }
                }
                Section {
                    TextField("Target in \(store.currency) (optional)", text: $target)
                        .keyboardType(.decimalPad)
                    Picker("Whose goal", selection: $goal.owner) {
                        Text("Mine").tag(MemberID?.some(store.me))
                        Text("Whole household").tag(MemberID?.none)
                    }
                }
            }
            .navigationTitle(goal.title.isEmpty ? "New goal" : goal.title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        goal.title = goal.title.trimmingCharacters(in: .whitespaces)
                        if goal.emoji.isEmpty { goal.emoji = "🎯" }
                        goal.target = StatementNumbers.parse(target).flatMap { $0 > 0 ? $0 : nil }
                        store.save(goal)
                        dismiss()
                    }
                    .disabled(goal.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
