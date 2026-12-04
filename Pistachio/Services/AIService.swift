import Foundation

/// Runs the two AI jobs using whatever endpoint the user configured.
enum AIService {
    static func makeClient(_ configuration: AIConfiguration) throws -> AIClient {
        let key = KeychainStore.apiKey
        let isLocal = configuration.baseURL.contains("localhost") || configuration.baseURL.contains("127.0.0.1")
            || configuration.baseURL.contains(".local")
        guard !key.isEmpty || isLocal else { throw AIError.notConfigured }
        return AIClient(configuration: configuration, apiKey: key)
    }

    /// Sends the statement in chunks and joins the results. `progress` gets (done, total).
    static func parseStatement(
        text: String,
        currency: String,
        configuration: AIConfiguration,
        progress: @MainActor (Int, Int) -> Void
    ) async throws -> [ParsedTransaction] {
        let client = try makeClient(configuration)
        let chunks = StatementChunker.chunks(text)
        var all: [ParsedTransaction] = []
        for (i, chunk) in chunks.enumerated() {
            await progress(i, chunks.count)
            let answer = try await client.complete(StatementPrompt.messages(statementText: chunk, currency: currency))
            all += try StatementPrompt.decode(answer)
        }
        await progress(chunks.count, chunks.count)
        return all.sorted { $0.date < $1.date }
    }

    static func generateInsights(
        summary: SpendingSummary,
        configuration: AIConfiguration
    ) async throws -> InsightPrompt.Answer {
        let client = try makeClient(configuration)
        let answer = try await client.complete(try InsightPrompt.messages(summary: summary))
        return try InsightPrompt.decode(answer)
    }

    /// Small round trip used by the "Test connection" button.
    static func test(_ configuration: AIConfiguration) async throws -> String {
        let client = try makeClient(configuration)
        let answer = try await client.complete([
            ChatMessage(role: "system", content: "Respond with JSON only."),
            ChatMessage(role: "user", content: #"Reply with {"ok":true}"#),
        ])
        return answer
    }
}
