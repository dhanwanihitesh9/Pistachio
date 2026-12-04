import SwiftUI

/// First launch of Pistachio. No account or sign-in: you either start a household on this
/// phone or join one by typing the household id shown on another member's phone. Along the
/// way it asks what you'd like to do with the money you save, which becomes your savings goal.
struct OnboardingView: View {
    @Environment(LedgerStore.self) private var store

    private enum Mode: String, CaseIterable, Identifiable {
        case create = "Start a household"
        case join = "Join a household"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .create
    @State private var myName = ""
    @State private var emoji = "🙂"
    @State private var householdName = ""
    @State private var currency = Locale.current.currency?.identifier ?? "AED"
    @State private var region = "UAE"
    @State private var joinID = ""
    @State private var goalTitle = GoalIdea.tresLeches.title
    @State private var goalEmoji = GoalIdea.tresLeches.emoji
    @State private var customGoal = ""
    @State private var goalTarget = ""

    private let emojis = ["🙂", "😎", "👩", "👨", "🧑", "👵", "👴", "🐱", "🐶", "🦊", "🌸", "⭐️"]
    static let currencies = ["AED", "SAR", "QAR", "KWD", "BHD", "OMR", "INR", "PKR", "USD", "EUR", "GBP", "CAD", "AUD", "SGD"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image("Logo")
                            .resizable()
                            .frame(width: 60, height: 60)
                            .clipShape(.rect(cornerRadius: 16))
                            .accessibilityHidden(true)
                        Text("Pistachio")
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .foregroundStyle(.white)
                        Text("Your household's money, together. Track shared expenses, split them fairly, settle up and save for the good stuff. Everything stays on your phones: no account, no server.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { HeroBackground() }
                    .clipShape(.rect(cornerRadius: 28))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                Section("You") {
                    TextField("Your name", text: $myName)
                        .textContentType(.givenName)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(emojis, id: \.self) { e in
                                Button { emoji = e } label: {
                                    Text(e).font(.title2)
                                        .frame(width: 44, height: 44)
                                        .background(e == emoji ? Color.accentColor.opacity(0.2) : Color.clear, in: .circle)
                                        .overlay { if e == emoji { Circle().stroke(Color.accentColor, lineWidth: 2) } }
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(e == emoji ? .isSelected : [])
                            }
                        }
                    }
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(GoalIdea.allCases) { idea in
                                let selected = customGoal.isEmpty && goalTitle == idea.title
                                Button {
                                    goalTitle = idea.title
                                    goalEmoji = idea.emoji
                                    customGoal = ""
                                } label: {
                                    Text("\(idea.emoji) \(idea.title)")
                                        .font(.subheadline)
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(selected ? Theme.pistachio.opacity(0.3) : Color.secondary.opacity(0.12), in: .capsule)
                                        .overlay { if selected { Capsule().stroke(Theme.pistachio, lineWidth: 2) } }
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    TextField("Something else? Type it here", text: $customGoal)
                    TextField("Target amount in \(currency) (optional)", text: $goalTarget)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("What will you do with your saved money?")
                } footer: {
                    Text("Our developer saves for pistachio tres leches, hence the name. Pistachio tracks how much less than usual you spend each month and counts it towards your goal. You can change it any time in Settings.")
                }

                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                if mode == .create {
                    Section {
                        TextField("Household name, e.g. Home", text: $householdName)
                        Picker("Currency", selection: $currency) {
                            ForEach(Self.currencies, id: \.self) { Text($0) }
                        }
                        LabeledContent("Region") {
                            TextField("Country, for AI tips", text: $region)
                                .multilineTextAlignment(.trailing)
                        }
                    } header: {
                        Text("Household")
                    } footer: {
                        Text("You'll get a household ID to share with the other members. They type it on their phone, then you sync once to link up.")
                    }
                } else {
                    Section {
                        TextField("Household ID, e.g. HH-7K2Q9M", text: $joinID)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    } header: {
                        Text("Household ID")
                    } footer: {
                        Text("Find it on the other phone under Settings → Household. After joining, sync with them once to bring over the household's settings and expenses.")
                    }
                }

            }
            .animation(.snappy, value: mode)
            .safeAreaInset(edge: .bottom) {
                Button {
                    submit()
                } label: {
                    Text(mode == .create ? "Create household" : "Join household")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .glassButton(prominent: true)
                .controlSize(.large)
                .disabled(!canSubmit)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
    }

    private var canSubmit: Bool {
        let nameOK = !myName.trimmingCharacters(in: .whitespaces).isEmpty
        switch mode {
        case .create: return nameOK
        case .join: return nameOK && joinID.filter { $0.isLetter || $0.isNumber }.count >= 6
        }
    }

    private func submit() {
        let name = myName.trimmingCharacters(in: .whitespaces)
        switch mode {
        case .create:
            let title = householdName.trimmingCharacters(in: .whitespaces)
            store.createHousehold(name: title.isEmpty ? "\(name)'s household" : title,
                                  currency: currency, region: region, myName: name, emoji: emoji)
        case .join:
            store.joinHousehold(id: joinID, myName: name, emoji: emoji)
        }
        let custom = customGoal.trimmingCharacters(in: .whitespaces)
        var goal = store.newGoal(title: custom.isEmpty ? goalTitle : custom, emoji: custom.isEmpty ? goalEmoji : "🎯")
        goal.target = StatementNumbers.parse(goalTarget).flatMap { $0 > 0 ? $0 : nil }
        store.save(goal)
    }
}
