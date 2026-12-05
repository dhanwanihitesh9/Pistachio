import SwiftUI

/// Settings for any OpenAI-compatible endpoint. The key is stored in the Keychain;
/// everything else in app settings.
struct AIConfigView: View {
    @Environment(LedgerStore.self) private var store
    @State private var config = AIConfiguration()
    @State private var apiKey = ""
    @State private var headersText = ""
    @State private var queryText = ""
    @State private var useTemperature = false
    @State private var temperature = 0.2
    @State private var testState: TestState = .idle
    @State private var loaded = false
    @State private var hasConsent = AIConsent.hasAnyGrant

    enum TestState: Equatable {
        case idle, running, ok(String), failed(String)
    }

    private struct Preset: Identifiable {
        var name: String
        var baseURL: String
        var model: String
        var authHeader = "Authorization"
        var authPrefix = "Bearer "
        var query: String = ""
        var id: String { name }
    }

    private let presets: [Preset] = [
        Preset(name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-5-mini"),
        Preset(name: "Azure OpenAI", baseURL: "https://YOUR-RESOURCE.openai.azure.com/openai/deployments/YOUR-DEPLOYMENT",
               model: "gpt-5-mini", authHeader: "api-key", authPrefix: "", query: "api-version=2024-10-21"),
        Preset(name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", model: "openai/gpt-5-mini"),
        Preset(name: "Ollama (local network)", baseURL: "http://192.168.1.10:11434/v1", model: "llama3.1"),
    ]

    var body: some View {
        Form {
            Section {
                Menu {
                    ForEach(presets) { p in
                        Button(p.name) { apply(p) }
                    }
                } label: {
                    Label("Start from a preset", systemImage: "wand.and.stars")
                }
            } footer: {
                Text("Works with any endpoint that speaks the OpenAI chat completions format.")
            }

            Section("Endpoint") {
                LabeledField("Base URL") {
                    TextField("https://api.openai.com/v1", text: $config.baseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                LabeledField("Path") {
                    TextField("/chat/completions", text: $config.chatPath)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                LabeledField("Model") {
                    TextField("gpt-5-mini", text: $config.model)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }

            Section {
                SecureField("API key", text: $apiKey)
                    .textContentType(.password)
                LabeledField("Header") {
                    TextField("Authorization", text: $config.authHeader)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                LabeledField("Prefix") {
                    TextField("Bearer ", text: $config.authPrefix)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            } header: {
                Text("Authentication")
            } footer: {
                Text("The key is kept in this phone's Keychain and never synced to other members.")
            }

            Section {
                Toggle("JSON response mode", isOn: $config.useJSONMode)
                Toggle("Set temperature", isOn: $useTemperature)
                if useTemperature {
                    HStack {
                        Slider(value: $temperature, in: 0...1, step: 0.1)
                        Text(temperature.formatted(.number.precision(.fractionLength(1)))).monospacedDigit()
                    }
                }
                Stepper("Timeout \(Int(config.timeoutSeconds)) s", value: $config.timeoutSeconds, in: 30...300, step: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Extra headers").font(.subheadline)
                    TextField("Name: value, one per line", text: $headersText, axis: .vertical)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Query parameters").font(.subheadline)
                    TextField("name=value, one per line", text: $queryText, axis: .vertical)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Turn off temperature for reasoning models that only accept the default. Turn off JSON mode if your server rejects response_format.")
            }

            Section {
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Label("Save and test connection", systemImage: "bolt.horizontal.circle")
                        Spacer()
                        switch testState {
                        case .running: ProgressView()
                        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        case .idle: EmptyView()
                        }
                    }
                }
                .disabled(testState == .running)
            } footer: {
                switch testState {
                case .ok(let reply): Text("Connected. The model replied: \(reply.prefix(80))")
                case .failed(let message): Text(message).foregroundStyle(.red)
                default: EmptyView()
                }
            }

            Section {
                Button("Ask again before sending data", role: .destructive) {
                    AIConsent.revokeAll()
                    hasConsent = false
                }
                .disabled(!hasConsent)
            } header: {
                Text("Privacy")
            } footer: {
                Text("AI is optional. Pistachio asks before it first sends anything to an AI service. Statement imports send the statement text, and insights send monthly totals only. The service you choose here receives that data under its own privacy policy.")
            }
        }
        .navigationTitle("AI configuration")
        .toolbarTitleDisplayMode(.inline)
        .sensoryFeedback(trigger: testState) { _, new in
            switch new {
            case .ok: return .success
            case .failed: return .error
            default: return nil
            }
        }
        .onAppear(perform: load)
        .onDisappear(perform: save)
    }

    private func load() {
        guard !loaded else { return }
        config = store.aiConfiguration
        apiKey = KeychainStore.apiKey
        headersText = config.extraHeaders.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        queryText = config.queryItems.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        useTemperature = config.temperature != nil
        temperature = config.temperature ?? 0.2
        loaded = true
    }

    private func save() {
        var c = config
        c.extraHeaders = Self.pairs(headersText, separator: ":")
        c.queryItems = Self.pairs(queryText, separator: "=")
        c.temperature = useTemperature ? temperature : nil
        c.baseURL = c.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        c.model = c.model.trimmingCharacters(in: .whitespacesAndNewlines)
        store.aiConfiguration = c
        KeychainStore.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func apply(_ p: Preset) {
        config.baseURL = p.baseURL
        config.model = p.model
        config.authHeader = p.authHeader
        config.authPrefix = p.authPrefix
        config.chatPath = "/chat/completions"
        queryText = p.query
    }

    @MainActor
    private func test() async {
        save()
        testState = .running
        do {
            let reply = try await AIService.test(store.aiConfiguration)
            testState = .ok(reply.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            testState = .failed(error.localizedDescription)
        }
    }

    static func pairs(_ text: String, separator: Character) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let i = line.firstIndex(of: separator) else { continue }
            let key = line[..<i].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { result[key] = value }
        }
        return result
    }
}

/// A form row with a fixed-width caption and a field.
private struct LabeledField<Field: View>: View {
    var title: String
    var field: Field

    init(_ title: String, @ViewBuilder field: () -> Field) {
        self.title = title
        self.field = field()
    }

    var body: some View {
        LabeledContent(title) { field.multilineTextAlignment(.trailing) }
    }
}
