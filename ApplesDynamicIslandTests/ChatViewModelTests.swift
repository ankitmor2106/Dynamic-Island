import Foundation
import Testing
@testable import ApplesDynamicIsland

@MainActor
struct ChatViewModelTests {
    @Test func freshChatPreservesDraftAndAvoidsEmptyHistoryRows() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = StorageService(baseDirectory: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vm = ChatViewModel(storage: storage)
        vm.startFreshChat()
        vm.startFreshChat()
        #expect(vm.conversations.isEmpty)
        vm.composerText = "Unsent draft"
        vm.startFreshChat()
        #expect(vm.composerText.isEmpty)
        #expect(vm.conversations.count == 1)
        vm.selectedConversationID = vm.conversations.first?.id
        #expect(vm.composerText == "Unsent draft")
        await Task.yield()
    }

    @Test func streamsReplyInjectsSyllabusAndSupportsMidConversationProviderSwitch() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VMTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = StorageService(baseDirectory: tempDir)
        let keychain = MockKeychainStore()

        let openAIHost = "vm-openai.mock.test"
        let anthropicHost = "vm-anthropic.mock.test"

        let openAIProvider = ProviderConfig(
            displayName: "OpenAI",
            kind: .openai,
            baseURL: "https://\(openAIHost)/v1",
            defaultModel: "gpt-4o"
        )
        let anthropicProvider = ProviderConfig(
            displayName: "Anthropic",
            kind: .anthropic,
            baseURL: "https://\(anthropicHost)",
            defaultModel: "claude-sonnet-4-6"
        )

        try keychain.saveAPIKey("sk-openai", for: openAIProvider.id)
        try keychain.saveAPIKey("sk-anthropic", for: anthropicProvider.id)
        try await storage.saveProviders([openAIProvider, anthropicProvider])

        MockURLProtocol.registerHandler(forHost: openAIHost) { request in
            let url = try #require(request.url)
            let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
            let messages = body?["messages"] as? [[String: Any]]
            let systemContent = messages?.first?["content"] as? String ?? ""
            #expect(systemContent.contains(CourseDocument.attachmentInstruction))
            #expect(systemContent.contains("Grading is 50% homework"))

            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"Homework is 50%.\"}}]}\n\ndata: [DONE]\n\n"
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(sse.utf8))
        }

        MockURLProtocol.registerHandler(forHost: anthropicHost) { request in
            let url = try #require(request.url)
            let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
            #expect(body?["model"] as? String == "claude-opus-4-6")

            let sse = """
            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Confirmed: 50% homework."}}

            event: message_stop
            data: {"type":"message_stop"}

            """
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(sse.utf8))
        }

        let vm = ChatViewModel(
            storage: storage,
            keychain: keychain,
            urlSession: MockURLProtocol.makeSession()
        )
        await vm.loadInitialData()

        let conv = vm.createNewConversation()
        let syllabusURL = tempDir.appendingPathComponent("syllabus.txt")
        try "Grading is 50% homework and 50% exams.".write(to: syllabusURL, atomically: true, encoding: .utf8)

        await vm.attachDocument(from: syllabusURL, to: conv.id)
        #expect(vm.selectedConversation?.attachedDocument?.fileName == "syllabus.txt")

        vm.composerText = "How is the class graded?"
        vm.sendCurrentMessage()

        // Wait for streaming task completion
        try await waitUntil { !vm.isCurrentConversationStreaming }

        #expect(vm.selectedConversation?.messages.count == 2)
        #expect(vm.selectedConversation?.messages.last?.content == "Homework is 50%.")

        // Switch provider & model mid-conversation, then regenerate!
        vm.selectProvider(anthropicProvider, for: conv.id)
        vm.selectModel("claude-opus-4-6", for: conv.id)
        vm.regenerateLastResponse()

        try await waitUntil { !vm.isCurrentConversationStreaming }

        #expect(vm.selectedConversation?.providerConfigID == anthropicProvider.id)
        #expect(vm.selectedConversation?.model == "claude-opus-4-6")
        #expect(vm.selectedConversation?.messages.last?.content == "Confirmed: 50% homework.")

        // Removing document clears attachment
        vm.removeDocument(from: conv.id)
        #expect(vm.selectedConversation?.attachedDocument == nil)
    }

    @Test func handlesRateLimitAndTransportErrorsGracefully() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VMErrorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = StorageService(baseDirectory: tempDir)
        let keychain = MockKeychainStore()
        let host = "vm-ratelimit.mock.test"
        let provider = ProviderConfig(
            displayName: "RateLimitedProvider",
            kind: .openai,
            baseURL: "https://\(host)/v1",
            defaultModel: "gpt-4o"
        )
        try keychain.saveAPIKey("sk-test", for: provider.id)
        try await storage.saveProviders([provider])
        let previous = Conversation(
            title: "Previous chat", providerConfigID: provider.id, model: provider.defaultModel,
            attachedDocument: CourseDocument(fileName: "notes.txt", fileExtension: "txt", extractedText: "Private notes")
        )
        try await storage.saveConversation(previous)

        MockURLProtocol.registerHandler(forHost: host) { request in
            let url = try #require(request.url)
            let bodyData = try #require(request.httpBody)
            let payload = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            let messages = try #require(payload?["messages"] as? [[String: Any]])
            #expect(messages.count == 1)
            #expect(messages.first?["role"] as? String == "user")
            let response = HTTPURLResponse(
                url: url,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "12s"]
            )!
            let body = #"{"error":{"message":"Too many requests","type":"rate_limit_error"}}"#
            return (response, Data(body.utf8))
        }

        let vm = ChatViewModel(
            storage: storage,
            keychain: keychain,
            urlSession: MockURLProtocol.makeSession()
        )
        await vm.loadInitialData()
        #expect(vm.selectedConversationID == nil)
        #expect(vm.conversations.first?.attachedDocument?.fileName == "notes.txt")
        #expect(vm.preferredProviderID == provider.id)
        vm.composerText = "Test rate limit"
        vm.sendCurrentMessage()
        #expect(vm.selectedConversation?.messages.first?.content == "Test rate limit")
        #expect(vm.emptyStateDraft.isEmpty)
        #expect(vm.composerText.isEmpty)

        try await waitUntil { !vm.isCurrentConversationStreaming }

        let assistantError = vm.selectedConversation?.messages.last?.errorMessage ?? ""
        #expect(assistantError.contains("rate limit reached"))
        #expect(assistantError.contains("12s"))
    }

    private func waitUntil(timeoutSeconds: Double = 3.0, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !condition() {
            if Date() > deadline {
                Issue.record("Timed out waiting for async condition")
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }
}
