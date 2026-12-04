import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Settings for any OpenAI-compatible chat completions endpoint (OpenAI, Azure OpenAI,
/// OpenRouter, a local Ollama or LM Studio server, and so on). The API key itself is
/// kept in the Keychain, never in this struct.
struct AIConfiguration: Codable, Equatable {
    var baseURL: String = "https://api.openai.com/v1"
    /// Appended to `baseURL`.
    var chatPath: String = "/chat/completions"
    var model: String = "gpt-5-mini"
    /// Header the key goes in. OpenAI uses `Authorization`, Azure uses `api-key`.
    var authHeader: String = "Authorization"
    /// Prefix before the key in that header, e.g. "Bearer ". Leave empty for Azure.
    var authPrefix: String = "Bearer "
    /// Extra headers such as `OpenAI-Organization` or `HTTP-Referer`.
    var extraHeaders: [String: String] = [:]
    /// Extra query items such as Azure's `api-version`.
    var queryItems: [String: String] = [:]
    /// Some reasoning models only accept the default temperature; nil leaves it out.
    var temperature: Double? = nil
    /// Sends `response_format: {"type":"json_object"}`. Turn off for servers that reject it.
    var useJSONMode: Bool = true
    var timeoutSeconds: Double = 120

    func endpoint() throws -> URL {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = chatPath.hasPrefix("/") ? chatPath : "/" + chatPath
        guard var components = URLComponents(string: base + path), components.scheme?.hasPrefix("http") == true else {
            throw AIError.badConfiguration("The base URL isn't a valid http(s) address.")
        }
        if !queryItems.isEmpty {
            components.queryItems = (components.queryItems ?? []) + queryItems.sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw AIError.badConfiguration("The base URL isn't valid.") }
        return url
    }
}

enum AIError: LocalizedError {
    case notConfigured
    case badConfiguration(String)
    case http(Int, String)
    case emptyResponse
    case unreadableJSON(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Add an AI endpoint and key in Settings → AI configuration first."
        case let .badConfiguration(m): return m
        case let .http(code, body): return "The AI endpoint returned HTTP \(code). \(body.prefix(300))"
        case .emptyResponse: return "The AI endpoint returned an empty answer."
        case let .unreadableJSON(m): return "The AI answer couldn't be read: \(m)"
        }
    }
}

struct ChatMessage: Codable, Equatable {
    var role: String
    var content: String
}

struct AIClient {
    var configuration: AIConfiguration
    var apiKey: String
    var session: URLSession = .shared

    func makeRequest(_ messages: [ChatMessage]) throws -> URLRequest {
        var request = URLRequest(url: try configuration.endpoint(), timeoutInterval: configuration.timeoutSeconds)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue(configuration.authPrefix + apiKey, forHTTPHeaderField: configuration.authHeader)
        }
        for (k, v) in configuration.extraHeaders { request.setValue(v, forHTTPHeaderField: k) }

        var body: [String: Any] = [
            "model": configuration.model,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
        ]
        if let t = configuration.temperature { body["temperature"] = t }
        if configuration.useJSONMode { body["response_format"] = ["type": "json_object"] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func complete(_ messages: [ChatMessage]) async throws -> String {
        let request = try makeRequest(messages)
        let (data, response) = try await Self.send(request, session: session)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AIError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        return try Self.extractContent(data)
    }

    private static func send(_ request: URLRequest, session: URLSession) async throws -> (Data, URLResponse?) {
        #if canImport(FoundationNetworking)
        // swift-corelibs-foundation: use the completion-handler API for portability.
        return try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let error { continuation.resume(throwing: error); return }
                continuation.resume(returning: (data ?? Data(), response))
            }.resume()
        }
        #else
        let (data, response) = try await session.data(for: request)
        return (data, response)
        #endif
    }

    static func extractContent(_ data: Data) throws -> String {
        struct Response: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { var content: String? }
                var message: Message
            }
            var choices: [Choice]
        }
        guard let content = try? JSONDecoder().decode(Response.self, from: data).choices.first?.message.content,
              !content.isEmpty else { throw AIError.emptyResponse }
        return content
    }

    /// Pulls the JSON object out of an answer that may be wrapped in prose or ``` fences.
    static func jsonObjectData(from text: String) throws -> Data {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw AIError.unreadableJSON("no JSON object found")
        }
        return Data(text[start...end].utf8)
    }
}
