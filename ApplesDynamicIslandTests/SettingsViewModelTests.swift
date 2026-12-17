import Foundation
import Testing
@testable import ApplesDynamicIsland

@MainActor
struct SettingsViewModelTests {
    @Test func reusesAuthorizedKeyUntilClearReplacementOrDeletion() throws {
        let store = MockKeychainStore()
        let session = SessionKeychain(backing: store)
        let id = UUID()
        try store.saveAPIKey("first", for: id)
        for _ in 0..<10 {
            #expect(try session.loadAPIKey(for: id) == "first")
        }
        #expect(store.readCount == 1)
        session.clear()
        #expect(try session.loadAPIKey(for: id) == "first")
        #expect(store.readCount == 2)
        try session.saveAPIKey("second", for: id)
        #expect(try session.loadAPIKey(for: id) == "second")
        try session.deleteAPIKey(for: id)
        #expect(try session.loadAPIKey(for: id) == nil)
    }

    @Test func savesAPIKeyOnlyToKeychainTestsConnectionAndDeletesProvider() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SettingsVMTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = StorageService(baseDirectory: tempDir)
        let keychain = MockKeychainStore()
        let host = "settings-mock.test"

        MockURLProtocol.registerHandler(forHost: host) { request in
            let url = try #require(request.url)
            let key = request.value(forHTTPHeaderField: "Authorization")
            if key == "Bearer valid-secret-key" {
                let json = #"{"data":[{"id":"gpt-4o"},{"id":"gpt-4.1"}]}"#
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
            }
            let err = #"{"error":{"message":"Incorrect API key provided","type":"invalid_request_error","code":"invalid_api_key"}}"#
            return (HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!, Data(err.utf8))
        }

        let chatVM = ChatViewModel(storage: storage, keychain: keychain, urlSession: MockURLProtocol.makeSession())
        await chatVM.loadInitialData()

        let settingsVM = SettingsViewModel(
            chatViewModel: chatVM,
            keychain: keychain,
            urlSession: MockURLProtocol.makeSession()
        )
        settingsVM.beginNewProvider(kind: .openAICompatible)
        settingsVM.draftDisplayName = "Custom Mock"
        settingsVM.draftBaseURL = "https://\(host)/v1"
        settingsVM.draftDefaultModel = ""
        settingsVM.draftAPIKey = "wrong-key"

        await settingsVM.testConnection()
        if case .failure(let message) = settingsVM.connectionTestState {
            #expect(message.contains("Authentication failed"))
        } else {
            Issue.record("Expected failure connection state for invalid key")
        }

        settingsVM.draftAPIKey = "valid-secret-key"
        await settingsVM.testConnection()
        if case .success(let message) = settingsVM.connectionTestState {
            #expect(message.contains("2 models"))
        } else {
            Issue.record("Expected success connection state")
        }
        #expect(settingsVM.availableModels.contains("gpt-4.1"))

        let saved = await settingsVM.saveCurrentProvider()
        let savedConfig = try #require(saved)

        settingsVM.selectProvider(savedConfig)
        #expect(settingsVM.draftAPIKey.isEmpty)
        #expect(settingsVM.hasSavedKey)
        settingsVM.draftDisplayName = "Renamed"
        let renamed = await settingsVM.saveCurrentProvider()
        #expect(renamed != nil)
        #expect(keychain.readCount == 0)
        await settingsVM.testConnection()
        #expect(keychain.readCount == 1)
        settingsVM.draftBaseURL = "https://other.mock.test/v1"
        let changedEndpoint = await settingsVM.saveCurrentProvider()
        #expect(changedEndpoint == nil)
        #expect(keychain.readCount == 1)

        // Key is saved in Keychain, never in providers.json
        #expect(try keychain.loadAPIKey(for: savedConfig.id) == "valid-secret-key")
        let providersJSON = try String(contentsOf: tempDir.appendingPathComponent("providers.json"), encoding: .utf8)
        #expect(!providersJSON.contains("valid-secret-key"))

        // Deleting provider removes both config and Keychain key
        await settingsVM.deleteProvider(id: savedConfig.id)
        #expect(chatVM.providers.isEmpty)
        #expect(try keychain.loadAPIKey(for: savedConfig.id) == nil)
    }
}
