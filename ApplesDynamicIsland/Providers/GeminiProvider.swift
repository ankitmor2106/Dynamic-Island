import Foundation

extension ProviderKind {
    static let gemini = ProviderKind(rawValue: "gemini")
}

/// Google Gemini provider (`streamGenerateContent?alt=sse` and `v1beta/models`).
struct GeminiProvider: ChatProvider {
    static let defaultBaseURL = "https://generativelanguage.googleapis.com"

    static let descriptor = ProviderDescriptor(
        kind: .gemini,
        displayName: "Google Gemini",
        subtitle: "Gemini generateContent / streamGenerateContent API",
        requiresAPIKey: true,
        supportsCustomBaseURL: false,
        defaultBaseURL: defaultBaseURL,
        baseURLPlaceholder: defaultBaseURL,
        apiKeyPlaceholder: "AIza... or AQ....",
        defaultModel: "gemini-3.1-flash-lite-preview",
        suggestedModels: [
            "gemini-3.1-flash-lite-preview",
            "gemini-3-flash-preview",
            "gemini-flash-lite-latest",
            "gemini-3.5-flash-lite",
            "gemini-3.5-flash"
        ],
        makeProvider: { config, apiKey, session in
            GeminiProvider(config: config, apiKey: apiKey, session: session)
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
        var normalizedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedModel.hasPrefix("models/") {
            normalizedModel = String(normalizedModel.dropFirst("models/".count))
        }
        let cleanModel = normalizedModel

        guard !trimmedKey.isEmpty else {
            return failingStream(AppError.missingAPIKey(providerName: config.displayName))
        }
        guard !cleanModel.isEmpty else {
            return failingStream(AppError.missingModel(providerName: config.displayName))
        }

        let encodedModel = cleanModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanModel
        guard let url = URL(string: "\(resolvedBaseURLString)/v1beta/models/\(encodedModel):streamGenerateContent?alt=sse") else {
            return failingStream(AppError.invalidBaseURL(resolvedBaseURLString))
        }

        let contents = messages.compactMap { message -> GeminiContent? in
            guard message.role == .user || message.role == .assistant else { return nil }
            guard !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let role = message.role == .user ? "user" : "model"
            return GeminiContent(role: role, parts: [GeminiPart(text: message.content)])
        }

        guard !contents.isEmpty else {
            return failingStream(AppError.decodingFailed(detail: "No valid user messages to send."))
        }

        let trimmedSystem = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let systemInstruction: GeminiSystemInstruction? = (trimmedSystem?.isEmpty == false)
            ? GeminiSystemInstruction(parts: [GeminiPart(text: trimmedSystem!)])
            : nil

        let payload = GeminiGenerateRequest(
            systemInstruction: systemInstruction,
            contents: contents
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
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
            requestedModel: cleanModel,
            session: session
        ) { event, continuation in
            let dataString = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dataString.isEmpty else { return false }
            guard let data = dataString.data(using: .utf8) else { return false }

            if let errorEnvelope = try? JSONDecoder().decode(GeminiErrorEnvelope.self, from: data),
               errorEnvelope.error != nil {
                throw AppError.fromHTTPResponse(
                    providerName: providerName,
                    statusCode: 400,
                    bodyData: data,
                    requestedModel: cleanModel
                )
            }

            guard let response = try? JSONDecoder().decode(GeminiStreamResponse.self, from: data) else {
                return false
            }

            if let blockReason = response.promptFeedback?.blockReason,
               (response.candidates?.isEmpty ?? true) {
                throw AppError.serverError(
                    providerName: providerName,
                    statusCode: 400,
                    message: "Prompt blocked by safety filter (\(blockReason))."
                )
            }

            if let parts = response.candidates?.first?.content?.parts {
                let text = parts
                    .filter { $0.thought != true }
                    .compactMap(\.text)
                    .joined()
                if !text.isEmpty {
                    continuation.yield(text)
                }
            }

            return false
        }
    }

    func listModels() async throws -> [String] {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedKey.isEmpty else {
            throw AppError.missingAPIKey(providerName: config.displayName)
        }
        guard let url = URL(string: "\(resolvedBaseURLString)/v1beta/models?pageSize=100") else {
            throw AppError.invalidBaseURL(resolvedBaseURLString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await ProviderHTTPClient.performJSONRequest(
            request,
            providerName: config.displayName,
            session: session
        )

        do {
            let decoded = try JSONDecoder().decode(GeminiModelsResponse.self, from: data)
            let models = decoded.models
                .filter { entry in
                    guard let methods = entry.supportedGenerationMethods else { return true }
                    return methods.contains("generateContent") || methods.contains("streamGenerateContent")
                }
                .map { entry -> String in
                    entry.name.hasPrefix("models/")
                        ? String(entry.name.dropFirst("models/".count))
                        : entry.name
                }
                .filter { !$0.isEmpty && Self.isLikelyChatModel($0) }
                .sorted()
            return models.isEmpty ? Self.descriptor.suggestedModels : models
        } catch {
            throw AppError.decodingFailed(detail: error.localizedDescription)
        }
    }

    private static func isLikelyChatModel(_ id: String) -> Bool {
        let lower = id.lowercased()
        let excludedSubstrings = [
            "-tts", "-image", "nano-banana", "lyria-", "transcribe", "robotics", "computer-use"
        ]
        return !excludedSubstrings.contains(where: { lower.contains($0) })
    }

    private func failingStream(_ error: Error) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: error)
        }
    }
}

private struct GeminiPart: Encodable {
    let text: String
}

private struct GeminiContent: Encodable {
    let role: String
    let parts: [GeminiPart]
}

private struct GeminiSystemInstruction: Encodable {
    let parts: [GeminiPart]
}

private struct GeminiGenerateRequest: Encodable {
    let systemInstruction: GeminiSystemInstruction?
    let contents: [GeminiContent]
}

private struct GeminiStreamResponse: Decodable {
    let candidates: [Candidate]?
    let promptFeedback: PromptFeedback?

    struct Candidate: Decodable {
        let content: Content?
        let finishReason: String?
    }

    struct Content: Decodable {
        let parts: [Part]?
    }

    struct Part: Decodable {
        let text: String?
        let thought: Bool?
    }

    struct PromptFeedback: Decodable {
        let blockReason: String?
    }
}

private struct GeminiErrorEnvelope: Decodable {
    let error: ErrorPayload?

    struct ErrorPayload: Decodable {
        let message: String?
    }
}

private struct GeminiModelsResponse: Decodable {
    let models: [ModelEntry]

    struct ModelEntry: Decodable {
        let name: String
        let supportedGenerationMethods: [String]?
    }
}
