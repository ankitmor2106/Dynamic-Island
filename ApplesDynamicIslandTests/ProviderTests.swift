import Foundation
import Testing
@testable import ApplesDynamicIsland

struct ProviderTests {
    @Test func registryContainsAllFourBuiltInProviders() {
        let kinds = Set(ProviderRegistry.allDescriptors.map(\.kind))
        #expect(kinds.contains(.anthropic))
        #expect(kinds.contains(.openai))
        #expect(kinds.contains(.gemini))
        #expect(kinds.contains(.openAICompatible))
    }

    @Test func openAIURLNormalizationHandlesCommonForms() throws {
        #expect(try OpenAIWireClient.normalizeBaseURL("http://localhost:11434").absoluteString == "http://localhost:11434/v1")
        #expect(try OpenAIWireClient.normalizeBaseURL("http://localhost:11434/v1/").absoluteString == "http://localhost:11434/v1")
        #expect(try OpenAIWireClient.normalizeBaseURL("https://openrouter.ai/api/v1/chat/completions").absoluteString == "https://openrouter.ai/api/v1")
        #expect(try OpenAIWireClient.normalizeBaseURL("https://api.groq.com/openai/v1").absoluteString == "https://api.groq.com/openai/v1")
    }

    @Test func anthropicStreamsSSEAndListsModels() async throws {
        let host = "anthropic.mock.test"
        MockURLProtocol.registerHandler(forHost: host) { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")

            if url.path.hasSuffix("/v1/models") {
                let json = #"{"data":[{"id":"claude-sonnet-4-6"},{"id":"claude-haiku-4-5"}]}"#
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(json.utf8))
            }

            let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
            #expect(body?["system"] as? String == "Be concise")
            #expect(body?["model"] as? String == "claude-sonnet-4-6")

            let sse = """
            event: message_start
            data: {"type":"message_start"}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello "}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"world!"}}

            event: message_stop
            data: {"type":"message_stop"}

            """
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(sse.utf8))
        }

        let config = ProviderConfig(
            displayName: "Anthropic",
            kind: .anthropic,
            baseURL: "https://\(host)",
            defaultModel: "claude-sonnet-4-6"
        )
        let provider = AnthropicProvider(config: config, apiKey: "sk-ant-test", session: MockURLProtocol.makeSession())

        let models = try await provider.listModels()
        #expect(models == ["claude-sonnet-4-6", "claude-haiku-4-5"])

        var output = ""
        let stream = provider.streamChat(
            messages: [ChatMessage(role: .user, content: "Hi")],
            model: "claude-sonnet-4-6",
            systemPrompt: "Be concise"
        )
        for try await chunk in stream {
            output += chunk
        }
        #expect(output == "Hello world!")
    }

    @Test func openAIStreamsSSEAndFiltersNonChatModels() async throws {
        let host = "openai.mock.test"
        MockURLProtocol.registerHandler(forHost: host) { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-openai-test")

            if url.path.hasSuffix("/models") {
                let json = #"{"data":[{"id":"gpt-4o"},{"id":"text-embedding-3-small"},{"id":"whisper-1"},{"id":"o3-mini"}]}"#
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(json.utf8))
            }

            let sse = """
            data: {"choices":[{"delta":{"content":"Course "}}]}

            data: {"choices":[{"delta":{"content":"overview."}}]}

            data: [DONE]

            """
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(sse.utf8))
        }

        let config = ProviderConfig(
            displayName: "OpenAI",
            kind: .openai,
            baseURL: "https://\(host)/v1",
            defaultModel: "gpt-4o"
        )
        let provider = OpenAIProvider(config: config, apiKey: "sk-openai-test", session: MockURLProtocol.makeSession())

        let models = try await provider.listModels()
        #expect(models == ["gpt-4o", "o3-mini"])

        var output = ""
        for try await chunk in provider.streamChat(
            messages: [ChatMessage(role: .user, content: "Hello")],
            model: "gpt-4o",
            systemPrompt: nil
        ) {
            output += chunk
        }
        #expect(output == "Course overview.")
    }

    @Test func geminiStreamsSSEMapsRolesAndDetectsInvalidKey() async throws {
        let host = "gemini.mock.test"
        MockURLProtocol.registerHandler(forHost: host) { request in
            let url = try #require(request.url)
            let key = request.value(forHTTPHeaderField: "x-goog-api-key")

            if key == "bad-key" {
                let errorJSON = #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#
                let response = HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!
                return (response, Data(errorJSON.utf8))
            }

            if url.path.hasSuffix("/v1beta/models") {
                let json = #"{"models":[{"name":"models/gemini-2.5-flash","supportedGenerationMethods":["generateContent"]},{"name":"models/embedding-001","supportedGenerationMethods":["embedContent"]}]}"#
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(json.utf8))
            }

            let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
            let contents = body?["contents"] as? [[String: Any]]
            #expect(contents?.count == 2)
            #expect(contents?[0]["role"] as? String == "user")
            #expect(contents?[1]["role"] as? String == "model")

            let sse = """
            data: {"candidates":[{"content":{"parts":[{"text":"Internal thought","thought":true},{"text":"Midterm is "}]} }]}

            data: {"candidates":[{"content":{"parts":[{"text":"October 14."}]}}]}

            """
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(sse.utf8))
        }

        let config = ProviderConfig(
            displayName: "Gemini",
            kind: .gemini,
            baseURL: "https://\(host)",
            defaultModel: "gemini-2.5-flash"
        )
        let session = MockURLProtocol.makeSession()
        let provider = GeminiProvider(config: config, apiKey: "good-key", session: session)

        let models = try await provider.listModels()
        #expect(models == ["gemini-2.5-flash"])

        var output = ""
        let history = [
            ChatMessage(role: .user, content: "Hi"),
            ChatMessage(role: .assistant, content: "Hello")
        ]
        for try await chunk in provider.streamChat(messages: history, model: "models/gemini-2.5-flash", systemPrompt: "TA") {
            output += chunk
        }
        #expect(output == "Midterm is October 14.")

        let badProvider = GeminiProvider(config: config, apiKey: "bad-key", session: session)
        await #expect(throws: AppError.invalidAPIKey(providerName: "Gemini")) {
            _ = try await badProvider.listModels()
        }
    }

    @Test func openAICompatibleAllowsKeylessLocalEndpointsAndMapsErrors() async throws {
        let host = "ollama.mock.test"
        MockURLProtocol.registerHandler(forHost: host) { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)

            if url.path.hasSuffix("/models") {
                let json = #"{"data":[{"id":"llama3.2"}]}"#
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(json.utf8))
            }

            let errorJSON = #"{"error":{"message":"This model's maximum context length is 8192 tokens.","code":"context_length_exceeded"}}"#
            let response = HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (response, Data(errorJSON.utf8))
        }

        let config = ProviderConfig(
            displayName: "Local Ollama",
            kind: .openAICompatible,
            baseURL: "http://\(host):11434",
            defaultModel: "llama3.2"
        )
        let provider = OpenAICompatibleProvider(config: config, apiKey: nil, session: MockURLProtocol.makeSession())

        let models = try await provider.listModels()
        #expect(models == ["llama3.2"])

        do {
            for try await _ in provider.streamChat(
                messages: [ChatMessage(role: .user, content: "Long text")],
                model: "llama3.2",
                systemPrompt: nil
            ) {}
            Issue.record("Expected contextTooLong error")
        } catch let appError as AppError {
            #expect(appError == .contextTooLong(
                providerName: "Local Ollama",
                detail: "This model's maximum context length is 8192 tokens."
            ))
        }
    }
}
