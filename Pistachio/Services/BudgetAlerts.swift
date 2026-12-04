import Foundation
import UserNotifications

/// Local notifications when a household budget reaches 80% and 100% for the current month.
/// Each threshold notifies once per category per month on each phone.
@MainActor
enum BudgetAlerts {
    private static let defaults = UserDefaults.standard

    private static let presenter = ForegroundPresenter()

    /// Show alerts as banners even while the app is open, since that's usually when a save
    /// pushes a budget over.
    static func install() {
        UNUserNotificationCenter.current().delegate = presenter
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func check(store: LedgerStore, now: Date = Date()) {
        let month = MonthKey.from(now)
        let totals = LocalInsights.categoryTotals(store.expenses, month: month)
        for budget in store.budgets {
            let spent = totals[budget.categoryValue] ?? 0
            let level = BudgetSuggester.level(spent: spent, limit: budget.monthlyLimit)
            guard level != .fine else { continue }
            let key = "budgetAlert.\(month).\(budget.category).\(level == .over ? "over" : "warning")"
            guard !defaults.bool(forKey: key) else { continue }
            defaults.set(true, forKey: key)
            notify(budget: budget, spent: spent, over: level == .over, currency: store.currency)
        }
    }

    private static func notify(budget: Budget, spent: Decimal, over: Bool, currency: String) {
        let content = UNMutableNotificationContent()
        let title = budget.categoryValue.title
        content.title = over ? "\(title) budget used up" : "\(title) budget at 80%"
        content.body = "\(spent.formatted(.currency(code: currency).precision(.fractionLength(0)))) of "
            + "\(budget.monthlyLimit.formatted(.currency(code: currency).precision(.fractionLength(0)))) spent this month."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "budget-\(budget.category)-\(over)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
