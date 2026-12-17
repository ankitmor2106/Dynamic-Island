import Foundation

extension ProviderKind {
    static let openai = ProviderKind(rawValue: "openai")
}

/// Official OpenAI Chat Completions provider (`POST /v1/chat/completions`, `GET /v1/models`).
struct OpenAIProvider: ChatProvider {
    static let defaultBaseURL = "https://api.openai.com/v1"

    static let descriptor = ProviderDescriptor(
        kind: .openai,
        displayName: "OpenAI (ChatGPT)",
        subtitle: "OpenAI Chat Completions API",
        requiresAPIKey: true,
        supportsCustomBaseURL: false,
        defaultBaseURL: defaultBaseURL,
        baseURLPlaceholder: defaultBaseURL,
        apiKeyPlaceholder: "sk-...",
        defaultModel: "gpt-4o",
        suggestedModels: [
            "gpt-4o",
            "gpt-4o-mini",
            "gpt-4.1",
            "o3-mini"
        ],
        makeProvider: { config, apiKey, session in
            OpenAIProvider(config: config, apiKey: apiKey, session: session)
        }
    )

    private let config: ProviderConfig
    private let apiKey: String?
    private let session: URLSession

    init(config: ProviderConfig, apiKey: String?, session: URLSession = .shared) {
        self.config = config
        self.apiKey = apiKey
        self.session = session
    }

    func streamChat(
        messages: [ChatMessage],
        model: String,
        systemPrompt: String?
    ) -> AsyncThrowingStream<String, Error> {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedKey.isEmpty else {
            return AsyncThrowingStream { $0.finish(throwing: AppError.missingAPIKey(providerName: config.displayName)) }
        }

        return OpenAIWireClient.streamChat(
            baseURLString: config.baseURL.isEmpty ? Self.defaultBaseURL : config.baseURL,
            providerName: config.displayName,
            apiKey: trimmedKey,
            messages: messages,
            model: model,
            systemPrompt: systemPrompt,
            session: session
        )
    }

    func listModels() async throws -> [String] {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedKey.isEmpty else {
            throw AppError.missingAPIKey(providerName: config.displayName)
        }

        let models = try await OpenAIWireClient.listModels(
            baseURLString: config.baseURL.isEmpty ? Self.defaultBaseURL : config.baseURL,
            providerName: config.displayName,
            apiKey: trimmedKey,
            session: session
        )

        let filtered = models.filter(Self.isLikelyChatModel)
        return filtered.isEmpty ? models : filtered.sorted()
    }

    private static func isLikelyChatModel(_ id: String) -> Bool {
        let lower = id.lowercased()
        let excludedPrefixes = [
            "text-embedding", "embedding", "whisper", "tts-", "dall-e",
            "omni-moderation", "text-moderation", "babbage", "davinci",
            "gpt-image", "sora", "gpt-audio", "gpt-realtime"
        ]
        if excludedPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return false
        }
        if lower.contains("transcribe") || lower.contains("realtime") || lower.contains("tts") {
            return false
        }
        return true
    }
}

/// Shared Chat Completions & Models client used by both `OpenAIProvider` and `OpenAICompatibleProvider`.
enum OpenAIWireClient {
    static func normalizeBaseURL(_ raw: String) throws -> URL {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        for suffix in ["/chat/completions", "/models"] where trimmed.lowercased().hasSuffix(suffix) {
            trimmed = String(trimmed.dropLast(suffix.count))
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }

        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = components.host, !host.isEmpty
        else {
            throw AppError.invalidBaseURL(raw)
        }

        if components.path.isEmpty || components.path == "/" {
            components.path = "/v1"
        }

        guard let normalized = components.url else {
            throw AppError.invalidBaseURL(raw)
        }
        return normalized
    }

    static func streamChat(
        baseURLString: String,
        providerName: String,
        apiKey: String?,
        messages: [ChatMessage],
        model: String,
        systemPrompt: String?,
        session: URLSession
    ) -> AsyncThrowingStream<String, Error> {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            return AsyncThrowingStream { $0.finish(throwing: AppError.missingModel(providerName: providerName)) }
        }

        let baseURL: URL
        do {
            baseURL = try normalizeBaseURL(baseURLString)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }

        let endpoint = baseURL.appendingPathComponent("chat").appendingPathComponent("completions")

        var wireMessages: [OpenAIWireMessage] = []
        if let systemPrompt, !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            wireMessages.append(OpenAIWireMessage(role: "system", content: systemPrompt))
        }
        for message in messages {
            guard message.role == .user || message.role == .assistant else { continue }
            guard !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            wireMessages.append(OpenAIWireMessage(role: message.role.rawValue, content: message.content))
        }

        let payload = OpenAIChatRequest(model: trimmedModel, stream: true, messages: wireMessages)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        }

        do {
            request.httpBody = try JSONEncoder().encode(payload)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: AppError.decodingFailed(detail: error.localizedDescription)) }
        }

        return ProviderHTTPClient.streamSSE(
            request: request,
            providerName: providerName,
            requestedModel: trimmedModel,
            session: session
        ) { event, continuation in
            let dataString = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dataString.isEmpty else { return false }
            if dataString == "[DONE]" {
                return true
            }

            guard let data = dataString.data(using: .utf8) else { return false }

            // Some OpenAI-compatible gateways return an error JSON inside an HTTP 200 SSE event.
            if let errorChunk = try? JSONDecoder().decode(OpenAIErrorEnvelope.self, from: data),
               errorChunk.error != nil {
                throw AppError.fromHTTPResponse(
                    providerName: providerName,
                    statusCode: 400,
                    bodyData: data,
                    requestedModel: trimmedModel
                )
            }

            guard let chunk = try? JSONDecoder().decode(OpenAIStreamChunk.self, from: data) else {
                return false
            }

            if let text = chunk.choices.first?.delta?.content, !text.isEmpty {
                continuation.yield(text)
            } else if let text = chunk.choices.first?.message?.content, !text.isEmpty {
                continuation.yield(text)
            }

            return false
        }
    }

    static func listModels(
        baseURLString: String,
        providerName: String,
        apiKey: String?,
        session: URLSession
    ) async throws -> [String] {
        let baseURL = try normalizeBaseURL(baseURLString)
        let endpoint = baseURL.appendingPathComponent("models")

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        }

        let data = try await ProviderHTTPClient.performJSONRequest(
            request,
            providerName: providerName,
            session: session
        )

        if let openAIList = try? JSONDecoder().decode(OpenAIModelsResponse.self, from: data) {
            return openAIList.data.map(\.id).filter { !$0.isEmpty }.sorted()
        }

        // Fallback for non-standard OpenAI-compatible servers that return { "models": [...] }
        if let fallbackList = try? JSONDecoder().decode(FallbackModelsResponse.self, from: data) {
            let ids = fallbackList.models.compactMap { $0.id ?? $0.name }.filter { !$0.isEmpty }
            return ids.sorted()
        }

        throw AppError.decodingFailed(detail: "Expected a JSON list of models from \(endpoint.absoluteString).")
    }
}

private struct OpenAIWireMessage: Encodable {
    let role: String
    let content: String
}

private struct OpenAIChatRequest: Encodable {
    let model: String
    let stream: Bool
    let messages: [OpenAIWireMessage]
}

private struct OpenAIStreamChunk: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let delta: Delta?
        let message: Delta?
    }

    struct Delta: Decodable {
        let content: String?
    }
}

private struct OpenAIErrorEnvelope: Decodable {
    let error: ErrorPayload?

    struct ErrorPayload: Decodable {
        let message: String?
    }
}

private struct OpenAIModelsResponse: Decodable {
    let data: [ModelEntry]

    struct ModelEntry: Decodable {
        let id: String
    }
}

private struct FallbackModelsResponse: Decodable {
    let models: [ModelEntry]

    struct ModelEntry: Decodable {
        let id: String?
        let name: String?
    }
}
