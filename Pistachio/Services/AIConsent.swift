import SwiftUI

/// App Review 5.1.2(i): before any personal data goes to a third-party AI service, say what is
/// sent and to whom, and get the person's permission. Permission is remembered per host, so
/// pointing the app at a different endpoint asks again.
enum AIConsent {
    private static let key = "ai.consentedHosts"

    static func host(of configuration: AIConfiguration) -> String {
        URL(string: configuration.baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host() ?? configuration.baseURL
    }

    static func isGranted(for configuration: AIConfiguration) -> Bool {
        let hosts = UserDefaults.standard.stringArray(forKey: key) ?? []
        return hosts.contains(host(of: configuration))
    }

    static func grant(for configuration: AIConfiguration) {
        var hosts = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        hosts.insert(host(of: configuration))
        UserDefaults.standard.set(Array(hosts).sorted(), forKey: key)
    }

    static func revokeAll() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static var hasAnyGrant: Bool {
        !(UserDefaults.standard.stringArray(forKey: key) ?? []).isEmpty
    }
}

/// What a given AI job sends, shown in the permission prompt.
enum AIDataUse {
    case statement
    case insights

    var detail: String {
        switch self {
        case .statement:
            return "The text of this statement (dates, merchants, amounts and anything else printed on it) will be sent to %@ so it can find the transactions."
        case .insights:
            return "Your monthly category totals, top merchants and budgets will be sent to %@ to write savings ideas. Individual transactions, notes and names are not sent."
        }
    }
}

private struct AIConsentPrompt: ViewModifier {
    @Binding var pending: (() -> Void)?
    var use: AIDataUse
    var configuration: AIConfiguration
    var onDeny: () -> Void

    func body(content: Content) -> some View {
        let host = AIConsent.host(of: configuration)
        content.alert(
            "Send data to \(host)?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
        ) {
            Button("Allow") {
                AIConsent.grant(for: configuration)
                let action = pending
                pending = nil
                action?()
            }
            Button("Don't Allow", role: .cancel) {
                pending = nil
                onDeny()
            }
        } message: {
            Text(String(format: use.detail, host)
                 + " This is the AI service you set up in Settings, not Pistachio. Its own privacy policy applies. You can turn this off in Settings → AI configuration.")
        }
    }
}

extension View {
    /// Shows the AI permission prompt while `pending` is set; runs it after the person allows.
    func aiConsentPrompt(
        pending: Binding<(() -> Void)?>, use: AIDataUse, configuration: AIConfiguration, onDeny: @escaping () -> Void = {}
    ) -> some View {
        modifier(AIConsentPrompt(pending: pending, use: use, configuration: configuration, onDeny: onDeny))
    }
}
