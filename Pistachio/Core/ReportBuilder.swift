import Foundation

/// Builds the monthly report as self-contained HTML. The iOS app prints it to a PDF
/// (see ReportPDF); keeping the content here makes it testable without UIKit.
enum ReportBuilder {
    struct Input {
        var household: Household
        var month: String
        var expenses: [Expense]
        var settlements: [Settlement]
        var accounts: [PaymentAccount]
        var insight: InsightReport?
        var generatedAt: Date = Date()
    }

    static func html(_ input: Input) -> String {
        let h = input.household
        let month = input.month
        let items = DashboardStats.live(input.expenses, month: month).sorted { $0.date < $1.date }
        let balance = BalanceCalculator.month(month, expenses: input.expenses, settlements: input.settlements, members: h.members)
        let change = DashboardStats.change(input.expenses, month: month)
        let money = { (d: Decimal) in formatMoney(d, h.currency) }
        let accountName = { (id: UUID?) -> String in
            guard let id else { return "No card set" }
            return input.accounts.first { $0.id == id }?.displayName ?? "Removed card"
        }

        var body = ""

        // Cover
        body += """
        <section class="cover">
          <div class="eyebrow">Monthly household report</div>
          <h1>\(esc(MonthKey.title(month)))</h1>
          <div class="sub">\(esc(h.name)) · \(esc(h.members.map(\.name).joined(separator: ", ")))</div>
          <div class="sub small">Generated \(esc(dateTime(input.generatedAt)))</div>
        </section>
        """

        // Summary
        let changeText: String
        if let pct = change.percent {
            changeText = "\(pct >= 0 ? "▲" : "▼") \(String(format: "%.0f", abs(pct) * 100))% vs \(esc(MonthKey.title(MonthKey.offset(month, by: -1))))"
        } else {
            changeText = "No spending last month to compare"
        }
        let top = DashboardStats.topCategory(input.expenses, month: month)
        body += """
        <h2>Summary</h2>
        <div class="kpis">
          <div class="kpi"><div class="label">Total spend</div><div class="value">\(money(balance.total))</div><div class="note">\(changeText)</div></div>
          <div class="kpi"><div class="label">Transactions</div><div class="value">\(items.count)</div><div class="note">\(items.filter(\.isShared).count) shared</div></div>
          <div class="kpi"><div class="label">Top category</div><div class="value">\(esc(top?.0.title ?? "–"))</div><div class="note">\(top.map { money($0.1) } ?? "")</div></div>
          <div class="kpi"><div class="label">Status</div><div class="value">\(balance.isSettled ? "Settled" : (balance.transfers.isEmpty ? "Square" : "Open"))</div><div class="note">\(balance.pending.count) pending confirmation</div></div>
        </div>
        """

        // Categories
        let cats = LocalInsights.categoryTotals(input.expenses, month: month).sorted { $0.value > $1.value }
        if !cats.isEmpty {
            body += "<h2>Spending by category</h2><table><tr><th>Category</th><th class=\"r\">Amount</th><th class=\"r\">Share</th></tr>"
            for (cat, amount) in cats {
                body += "<tr><td><span class=\"dot\" style=\"background:\(cat.hex)\"></span>\(esc(cat.title))</td><td class=\"r\">\(money(amount))</td><td class=\"r\">\(percent(amount, balance.total))</td></tr>"
            }
            body += "</table>"
        }

        // Members
        body += "<h2>Member shares</h2><table><tr><th>Member</th><th class=\"r\">Paid</th><th class=\"r\">Share</th><th class=\"r\">Settled</th><th class=\"r\">Net</th></tr>"
        for m in h.members {
            let t = balance.members[m.id] ?? MemberMonthTotals()
            body += "<tr><td>\(esc(m.emoji)) \(esc(m.name))</td><td class=\"r\">\(money(t.paid))</td><td class=\"r\">\(money(t.share))</td><td class=\"r\">\(money(t.settledOut - t.settledIn))</td><td class=\"r \(t.net < 0 ? "neg" : "pos")\">\(money(t.net))</td></tr>"
        }
        body += "</table>"

        // Cards
        let byAccount = DashboardStats.byAccount(input.expenses, month: month)
        if !byAccount.isEmpty {
            body += "<h2>Spending by card or account</h2><table><tr><th>Card / account</th><th class=\"r\">Transactions</th><th class=\"r\">Amount</th><th class=\"r\">Share</th></tr>"
            for a in byAccount {
                body += "<tr><td>\(esc(accountName(a.accountID)))</td><td class=\"r\">\(a.count)</td><td class=\"r\">\(money(a.total))</td><td class=\"r\">\(percent(a.total, balance.total))</td></tr>"
            }
            body += "</table>"
        }

        // Who owes whom
        body += "<h2>Who owes whom</h2>"
        if balance.transfers.isEmpty {
            body += "<p>\(balance.expenseCount == 0 ? "No expenses this month." : "Everyone is square for this month.")</p>"
        } else {
            body += "<table><tr><th>From</th><th>To</th><th class=\"r\">Amount</th></tr>"
            for t in balance.transfers {
                body += "<tr><td>\(esc(h.name(of: t.from)))</td><td>\(esc(h.name(of: t.to)))</td><td class=\"r\">\(money(t.amount))</td></tr>"
            }
            body += "</table>"
        }
        let settlements = balance.confirmed + balance.pending
        if !settlements.isEmpty {
            body += "<table><tr><th>Payment</th><th>Method</th><th>Status</th><th class=\"r\">Amount</th></tr>"
            for s in settlements {
                body += "<tr><td>\(esc(h.name(of: s.from))) → \(esc(h.name(of: s.to)))</td><td>\(esc(s.method))</td><td>\(s.isConfirmed ? "Confirmed" : "Waiting for confirmation")</td><td class=\"r\">\(money(s.amount))</td></tr>"
            }
            body += "</table>"
        }

        // AI advice
        if let insight = input.insight {
            body += "<h2>AI savings advice</h2><p>\(esc(insight.summary))</p>"
            let groups: [(String, [Suggestion])] = [
                ("Ways to save", insight.savings), ("Cards that fit your spending", insight.cards),
                ("Subscriptions to review", insight.subscriptions ?? []), ("Cheaper providers and platforms", insight.platforms),
                ("Habits to review", insight.habits), ("More tips", insight.tips ?? []),
            ]
            for (title, list) in groups where !list.isEmpty {
                body += "<h3>\(esc(title))</h3><ul>"
                for s in list {
                    let saving = s.estimatedMonthlySaving.map { " <span class=\"pos\">(\(esc($0)))</span>" } ?? ""
                    let provider = s.provider.map { " · \(esc($0))" } ?? ""
                    body += "<li><b>\(esc(s.title))</b>\(provider)\(saving)<br>\(esc(s.detail))</li>"
                }
                body += "</ul>"
            }
        }

        // Transactions
        body += "<h2>All transactions</h2><table class=\"tx\"><tr><th>Date</th><th>Merchant</th><th>Category</th><th>Card</th><th>Paid by</th><th>Split</th><th class=\"r\">Amount</th></tr>"
        for e in items {
            let split = h.members.map { String(format: "%.0f", e.shares[$0.id] ?? 0) }.joined(separator: "/")
            body += "<tr><td>\(esc(shortDate(e.date)))</td><td>\(esc(e.merchant))</td><td><span class=\"dot\" style=\"background:\(e.categoryValue.hex)\"></span>\(esc(e.categoryValue.title))</td><td>\(esc(accountName(e.accountID)))</td><td>\(esc(h.name(of: e.paidBy)))</td><td>\(split)</td><td class=\"r\">\(money(e.amount))</td></tr>"
        }
        body += "<tr class=\"total\"><td colspan=\"6\">Total</td><td class=\"r\">\(money(balance.total))</td></tr></table>"

        return """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body{font-family:-apple-system,Helvetica,Arial,sans-serif;color:#1d1d1f;font-size:11pt;margin:0}
        .cover{padding:28pt 24pt;border-radius:14pt;background:linear-gradient(135deg,#0A5C5C,#168073 60%,#F29E61);color:#fff;margin-bottom:18pt}
        .cover h1{font-size:30pt;margin:4pt 0}.eyebrow{text-transform:uppercase;letter-spacing:1.5pt;font-size:9pt;opacity:.85}
        .sub{font-size:12pt;opacity:.92}.small{font-size:9pt;margin-top:6pt}
        h2{font-size:15pt;margin:20pt 0 8pt;color:#0A5C5C}h3{font-size:12pt;margin:12pt 0 4pt}
        .kpis{display:flex;gap:8pt}.kpi{flex:1;border:1px solid #e3e3e8;border-radius:10pt;padding:8pt}
        .label{font-size:8.5pt;color:#6e6e73}.value{font-size:15pt;font-weight:700;margin:2pt 0}.note{font-size:8.5pt;color:#6e6e73}
        table{width:100%;border-collapse:collapse;margin-bottom:8pt}th{text-align:left;font-size:8.5pt;color:#6e6e73;border-bottom:1px solid #d2d2d7;padding:4pt}
        td{padding:4pt;border-bottom:1px solid #f0f0f2;font-size:9.5pt}.r{text-align:right}.tx td{font-size:8.5pt}
        .dot{display:inline-block;width:7pt;height:7pt;border-radius:4pt;margin-right:5pt}
        .neg{color:#C0392B}.pos{color:#1E8E4E}.total td{font-weight:700;border-top:1px solid #d2d2d7}
        tr{page-break-inside:avoid}
        </style></head><body>\(body)</body></html>
        """
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func formatMoney(_ d: Decimal, _ currency: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "en_US_POSIX")
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.groupingSize = 3
        return "\(currency) \(f.string(from: NSDecimalNumber(decimal: d)) ?? "\(d)")"
    }

    private static func percent(_ part: Decimal, _ total: Decimal) -> String {
        guard total > 0 else { return "" }
        return String(format: "%.0f%%", (part / total).doubleValue * 100)
    }

    private static func shortDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd MMM"
        return f.string(from: d)
    }

    private static func dateTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy, HH:mm"
        return f.string(from: d)
    }
}
