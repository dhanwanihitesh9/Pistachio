import SwiftUI

struct InsightsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var month = MonthKey.from(Date())
    @State private var isGenerating = false
    @State private var error: String?
    @State private var pendingAIConsent: (() -> Void)?

    var body: some View {
        let reports = store.insights.filter { $0.monthKey == month }
        let changes = LocalInsights.biggestChanges(store.expenses, month: month).filter { $0.change != 0 }.prefix(4)
        let recurring = LocalInsights.recurring(expenses: store.expenses, endingAt: month)
        let currency = store.currency

        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background { HeroBackground() }
                                .clipShape(.rect(cornerRadius: 14))
                                .symbolEffect(.pulse, isActive: isGenerating)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Savings coach").font(.headline)
                                Text("Ideas to spend less, better cards and cheaper platforms, based on your last 6 months.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            requestInsights()
                        } label: {
                            HStack {
                                if isGenerating { ProgressView().tint(.white) }
                                Text(isGenerating ? "Thinking…" : "Generate insights for \(MonthKey.title(month))")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .glassButton(prominent: true)
                        .controlSize(.large)
                        .disabled(isGenerating || store.expenses(in: month).isEmpty)
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("Only category totals, top merchants and budgets are sent to your AI endpoint. Never individual transactions, notes or names.")
                }

                if !changes.isEmpty {
                    Section("Compared with last month") {
                        ForEach(Array(changes)) { c in
                            HStack {
                                Label(c.category.title, systemImage: c.category.symbol)
                                Spacer()
                                Text("\(c.change > 0 ? "+" : "")\(Money.format(c.change, currency))")
                                    .foregroundStyle(c.change > 0 ? Color.orange : Color.green)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                if !recurring.isEmpty {
                    Section {
                        ForEach(recurring) { r in
                            HStack {
                                Text(r.merchant)
                                Spacer()
                                Text("~\(Money.format(r.averageAmount, currency))/mo").monospacedDigit()
                            }
                        }
                    } header: {
                        Text("Repeating charges")
                    } footer: {
                        Text("Charged in at least 3 of the last 4 months at a similar amount. Check which subscriptions you still use or could share.")
                    }
                }

                ForEach(reports) { report in
                    ReportSections(report: report)
                }

                if !reports.isEmpty {
                    Section {
                        ShareFileButton(title: "Share \(MonthKey.title(month)) report (PDF)", systemImage: "doc.richtext") {
                            try ReportPDF.make(store: store, month: month)
                        }
                    } footer: {
                        Text("Includes this advice, categories, cards, member shares and who owes whom.")
                    }
                }

                if reports.isEmpty && !isGenerating {
                    Section {
                        Text("No AI insights for \(MonthKey.title(month)) yet. Insights made on another member's phone show up here after you sync.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Insights")
            .toolbar {
                MainToolbar(router: router, emoji: store.profile?.emoji ?? "🙂")
                MonthToolbar(month: $month)
            }
            .animation(.snappy, value: reports.count)
            .aiConsentPrompt(pending: $pendingAIConsent, use: .insights, configuration: store.aiConfiguration)
            .alert("Couldn't generate insights", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }

    private func requestInsights() {
        do {
            _ = try AIService.makeClient(store.aiConfiguration) // fail early if AI isn't set up
        } catch {
            self.error = error.localizedDescription
            return
        }
        if AIConsent.isGranted(for: store.aiConfiguration) {
            Task { await generate() }
        } else {
            pendingAIConsent = { Task { await generate() } }
        }
    }

    @MainActor
    private func generate() async {
        guard let household = store.household else { return }
        isGenerating = true
        defer { isGenerating = false }
        let summary = SpendingSummary.build(household: household, expenses: store.expenses, budgets: store.budgets, focusMonth: month)
        do {
            let answer = try await AIService.generateInsights(summary: summary, configuration: store.aiConfiguration)
            let now = Date()
            store.add(InsightReport(
                id: UUID(), householdID: household.id, monthKey: month, model: store.aiConfiguration.model,
                summary: answer.summary, savings: answer.savings, cards: answer.cards, platforms: answer.platforms,
                habits: answer.habits, subscriptions: answer.subscriptions, tips: answer.tips, createdBy: store.me, createdAt: now, updatedAt: now, updatedBy: store.me,
                isDeleted: false))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ReportSections: View {
    @Environment(LedgerStore.self) private var store
    var report: InsightReport

    var body: some View {
        Section {
            Text(report.summary)
            Text("By \(store.name(report.createdBy)) · \(report.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(report.model)")
                .font(.caption2).foregroundStyle(.secondary)
        } header: {
            HStack {
                Text("Saving strategy")
                Spacer()
                Button("Delete", role: .destructive) { store.delete(report) }.font(.caption)
            }
        }
        group("Ways to save", "banknote", report.savings)
        group("Best cards for your top categories", "creditcard", report.cards)
        group("Cheaper providers and platforms", "storefront", report.platforms)
        group("Subscriptions to review", "repeat", report.subscriptions ?? [])
        group("Habits to review", "chart.line.downtrend.xyaxis", report.habits)
        group("More tips", "lightbulb.max", report.tips ?? [])
    }

    @ViewBuilder
    private func group(_ title: String, _ symbol: String, _ items: [Suggestion]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { s in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(s.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            if let saving = s.estimatedMonthlySaving, !saving.isEmpty {
                                Text(saving)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.green.opacity(0.12), in: .capsule)
                            }
                        }
                        if let provider = s.provider, !provider.isEmpty {
                            Text(provider).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(s.detail).font(.footnote)
                    }
                }
            } header: {
                Label(title, systemImage: symbol)
            }
        }
    }
}
