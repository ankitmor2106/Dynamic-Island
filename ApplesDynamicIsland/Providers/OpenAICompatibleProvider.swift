import Foundation

extension ProviderKind {
    static let openAICompatible = ProviderKind(rawValue: "openai_compatible")
}

/// Custom OpenAI-compatible provider supporting OpenRouter, Groq, Together, Mistral,
/// DeepSeek, Ollama, LM Studio, and any server exposing `/chat/completions` & `/models`.
struct OpenAICompatibleProvider: ChatProvider {
    static let descriptor = ProviderDescriptor(
        kind: .openAICompatible,
        displayName: "OpenAI-Compatible (Custom)",
        subtitle: "OpenRouter, Groq, Mistral, DeepSeek, Ollama, LM Studio, etc.",
        requiresAPIKey: false,
        supportsCustomBaseURL: true,
        defaultBaseURL: "http://localhost:11434/v1",
        baseURLPlaceholder: "https://openrouter.ai/api/v1 or http://localhost:11434/v1",
        apiKeyPlaceholder: "Optional for local servers (e.g. Ollama)",
        defaultModel: "llama3.2",
        suggestedModels: [
            "llama3.2",
            "qwen2.5-coder",
            "deepseek-chat",
            "mistral-large-latest"
        ],
        makeProvider: { config, apiKey, session in
            OpenAICompatibleProvider(config: config, apiKey: apiKey, session: session)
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
        OpenAIWireClient.streamChat(
            baseURLString: config.baseURL,
            providerName: config.displayName,
            apiKey: apiKey,
            messages: messages,
            model: model,
            systemPrompt: systemPrompt,
            session: session
        )
    }

    func listModels() async throws -> [String] {
        try await OpenAIWireClient.listModels(
            baseURLString: config.baseURL,
            providerName: config.displayName,
            apiKey: apiKey,
            session: session
        )
    }
}
