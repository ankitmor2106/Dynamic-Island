import Foundation
import Testing
@testable import ApplesDynamicIsland

struct StorageServiceTests {
    @Test func savesAndLoadsProvidersAndConversationsWithoutSecrets() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApplesDynamicIslandTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = StorageService(baseDirectory: tempDir)

        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let provider = ProviderConfig(
            displayName: "OpenAI",
            kind: .openai,
            baseURL: OpenAIProvider.defaultBaseURL,
            defaultModel: "gpt-4o",
            cachedModels: ["gpt-4o", "gpt-4o-mini"],
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        try await storage.saveProviders([provider])
        let loadedProviders = try await storage.loadProviders()
        #expect(loadedProviders == [provider])

        let providersJSON = try String(contentsOf: tempDir.appendingPathComponent("providers.json"), encoding: .utf8)
        #expect(!providersJSON.contains("apiKey"))

        let doc = CourseDocument(
            fileName: "CS101-Syllabus.pdf",
            fileExtension: "pdf",
            extractedText: "Office hours are Tuesdays 2-4 PM.",
            pageCount: 2
        )
        let older = Conversation(
            title: "Older Chat",
            messages: [ChatMessage(role: .user, content: "Hi")],
            providerConfigID: provider.id,
            model: "gpt-4o",
            updatedAt: Date(timeIntervalSince1970: 1000)
        )
        let newer = Conversation(
            title: "CS101 Syllabus",
            messages: [
                ChatMessage(role: .user, content: "When are office hours?"),
                ChatMessage(role: .assistant, content: "Tuesdays 2-4 PM.", providerName: "OpenAI", modelName: "gpt-4o")
            ],
            providerConfigID: provider.id,
            model: "gpt-4o",
            attachedDocument: doc,
            updatedAt: Date(timeIntervalSince1970: 2000)
        )

        try await storage.saveConversation(older)
        try await storage.saveConversation(newer)

        let loadedConversations = try await storage.loadConversations()
        #expect(loadedConversations.map(\.id) == [newer.id, older.id])
        #expect(loadedConversations.first?.attachedDocument?.fileName == "CS101-Syllabus.pdf")
        #expect(loadedConversations.first?.providerConfigID == provider.id)
        #expect(loadedConversations.first?.model == "gpt-4o")

        try await storage.deleteConversation(id: older.id)
        let afterDelete = try await storage.loadConversations()
        #expect(afterDelete.map(\.id) == [newer.id])
    }
}
