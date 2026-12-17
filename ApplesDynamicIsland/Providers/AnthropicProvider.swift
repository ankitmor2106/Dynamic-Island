import Foundation

extension ProviderKind {
    static let anthropic = ProviderKind(rawValue: "anthropic")
}

/// Anthropic Messages API provider (`POST /v1/messages` with SSE streaming).
struct AnthropicProvider: ChatProvider {
    static let defaultBaseURL = "https://api.anthropic.com"
    private static let apiVersion = "2023-06-01"

    static let descriptor = ProviderDescriptor(
        kind: .anthropic,
        displayName: "Anthropic (Claude)",
        subtitle: "Claude Messages API",
        requiresAPIKey: true,
        supportsCustomBaseURL: false,
        defaultBaseURL: defaultBaseURL,
        baseURLPlaceholder: defaultBaseURL,
        apiKeyPlaceholder: "sk-ant-...",
        defaultModel: "claude-sonnet-4-6",
        suggestedModels: [
            "claude-sonnet-4-6",
            "claude-sonnet-5-5",
            "claude-opus-4-6",
            "claude-haiku-4-5"
        ],
        makeProvider: { config, apiKey, session in
            AnthropicProvider(config: config, apiKey: apiKey, session: session)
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

    private var resolvedBaseURLString: String {
        let trimmed = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultBaseURL : trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func streamChat(
        messages: [ChatMessage],
        model: String,
        systemPrompt: String?
    ) -> AsyncThrowingStream<String, Error> {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedKey.isEmpty else {
            return failingStream(AppError.missingAPIKey(providerName: config.displayName))
        }
        guard !trimmedModel.isEmpty else {
            return failingStream(AppError.missingModel(providerName: config.displayName))
        }
        guard let url = URL(string: "\(resolvedBaseURLString)/v1/messages") else {
            return failingStream(AppError.invalidBaseURL(resolvedBaseURLString))
        }

        let normalizedMessages = Self.prepareMessages(messages)
        guard !normalizedMessages.isEmpty else {
            return failingStream(AppError.decodingFailed(detail: "No valid user messages to send."))
        }

        let systemText = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = AnthropicMessagesRequest(
            model: trimmedModel,
            maxTokens: 4096,
            stream: true,
            system: (systemText?.isEmpty == false) ? systemText : nil,
            messages: normalizedMessages
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        do {
            request.httpBody = try JSONEncoder().encode(payload)
        } catch {
            return failingStream(AppError.decodingFailed(detail: error.localizedDescription))
        }

        let providerName = config.displayName
        return ProviderHTTPClient.streamSSE(
            request: request,
            providerName: providerName,
            requestedModel: trimmedModel,
            session: session
        ) { event, continuation in
            let dataString = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dataString.isEmpty else { return false }

            guard let data = dataString.data(using: .utf8),
                  let envelope = try? JSONDecoder().decode(AnthropicStreamEvent.self, from: data)
            else {
                return false
            }

            if envelope.type == "error" || event.event == "error" {
                let message = envelope.error?.message ?? "Streaming error from Anthropic."
                let errorType = envelope.error?.type?.lowercased() ?? ""
                if errorType.contains("authentication") || errorType.contains("permission") {
                    throw AppError.invalidAPIKey(providerName: providerName)
                }
                if errorType.contains("rate_limit") {
                    throw AppError.rateLimited(providerName: providerName, retryAfter: nil)
                }
                if message.lowercased().contains("prompt is too long") || message.lowercased().contains("context") {
                    throw AppError.contextTooLong(providerName: providerName, detail: message)
                }
                throw AppError.serverError(providerName: providerName, statusCode: 400, message: message)
            }

            if envelope.type == "content_block_delta",
               envelope.delta?.type == "text_delta",
               let text = envelope.delta?.text,
               !text.isEmpty {
                continuation.yield(text)
            }

            return envelope.type == "message_stop" || event.event == "message_stop"
        }
    }

    func listModels() async throws -> [String] {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedKey.isEmpty else {
            throw AppError.missingAPIKey(providerName: config.displayName)
        }
        guard let url = URL(string: "\(resolvedBaseURLString)/v1/models?limit=100") else {
            throw AppError.invalidBaseURL(resolvedBaseURLString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await ProviderHTTPClient.performJSONRequest(
            request,
            providerName: config.displayName,
            session: session
        )

        do {
            let decoded = try JSONDecoder().decode(AnthropicModelsResponse.self, from: data)
            let ids = decoded.data.map(\.id).filter { !$0.isEmpty }
            return ids.isEmpty ? Self.descriptor.suggestedModels : ids
        } catch {
            throw AppError.decodingFailed(detail: error.localizedDescription)
        }
    }

    /// Anthropic Messages API requires alternating user/assistant messages and starts with user.
    static func prepareMessages(_ messages: [ChatMessage]) -> [AnthropicWireMessage] {
        var result: [AnthropicWireMessage] = []

        for message in messages {
            guard message.role == .user || message.role == .assistant else { continue }
            let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let role = message.role == .user ? "user" : "assistant"
            if result.isEmpty && role == "assistant" {
                continue
            }
            if let last = result.last, last.role == role {
                result[result.count - 1].content += "\n\n" + message.content
            } else {
                result.append(AnthropicWireMessage(role: role, content: message.content))
            }
        }

        return result
    }

    private func failingStream(_ error: Error) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: error)
        }
    }
}

struct AnthropicWireMessage: Codable, Equatable, Sendable {
    var role: String
    var content: String
}

private struct AnthropicMessagesRequest: Encodable {
    let model: String
    let maxTokens: Int
    let stream: Bool
    let system: String?
    let messages: [AnthropicWireMessage]

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case stream
        case system
        case messages
    }
}

private struct AnthropicStreamEvent: Decodable {
    let type: String
    let delta: Delta?
    let error: StreamError?

    struct Delta: Decodable {
        let type: String?
        let text: String?
    }

    struct StreamError: Decodable {
        let type: String?
        let message: String?
    }
}

private struct AnthropicModelsResponse: Decodable {
    let data: [ModelEntry]

    struct ModelEntry: Decodable {
        let id: String
    }
}
