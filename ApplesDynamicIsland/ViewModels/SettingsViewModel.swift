import Foundation
import Observation

enum ConnectionTestState: Equatable, Sendable {
    case idle
    case testing
    case success(message: String)
    case failure(message: String)
}

@Observable
@MainActor
final class SettingsViewModel {
    var selectedProviderID: UUID?

    // Editable draft fields for the selected provider
    var draftDisplayName: String = ""
    var draftKind: ProviderKind = .anthropic
    var draftBaseURL: String = ""
    var draftDefaultModel: String = ""
    var draftAPIKey: String = ""
    var removeSavedKey = false
    private(set) var hasSavedKey = false

    var keyPlaceholder: String {
        if removeSavedKey { return "Key will be removed on save" }
        if hasSavedKey { return "Saved in Keychain • Type to replace" }
        return selectedDescriptor?.apiKeyPlaceholder ?? "API Key"
    }
    var availableModels: [String] = []
    var isEditingNewProvider: Bool = false

    var connectionTestState: ConnectionTestState = .idle
    var isFetchingModels: Bool = false
    var statusNotice: String?
    var errorMessage: String?

    private weak var chatViewModel: ChatViewModel?
    private let keychain: KeychainStoring
    private let urlSession: URLSession

    init(
        chatViewModel: ChatViewModel,
        keychain: KeychainStoring = KeychainService.shared,
        urlSession: URLSession = ProviderHTTPClient.sharedSession
    ) {
        self.chatViewModel = chatViewModel
        self.keychain = keychain
        self.urlSession = urlSession
    }

    var providers: [ProviderConfig] {
        chatViewModel?.providers ?? []
    }

    var selectedDescriptor: ProviderDescriptor? {
        ProviderRegistry.descriptor(for: draftKind)
    }

    var hasAnyDraftContent: Bool {
        selectedProviderID != nil || isEditingNewProvider
    }

    func onAppear() {
        if selectedProviderID == nil && !isEditingNewProvider {
            if let first = providers.first {
                selectProvider(first)
            } else {
                beginNewProvider(kind: .anthropic)
            }
        } else if let id = selectedProviderID, let match = providers.first(where: { $0.id == id }) {
            loadDraft(from: match)
        }
    }

    func selectProvider(_ config: ProviderConfig) {
        isEditingNewProvider = false
        selectedProviderID = config.id
        loadDraft(from: config)
    }

    func beginNewProvider(kind: ProviderKind = .anthropic) {
        isEditingNewProvider = true
        selectedProviderID = nil
        connectionTestState = .idle
        statusNotice = nil
        errorMessage = nil

        let descriptor = ProviderRegistry.descriptor(for: kind)
        draftKind = kind
        draftDisplayName = descriptor?.displayName ?? "Custom Provider"
        draftBaseURL = descriptor?.defaultBaseURL ?? ""
        draftDefaultModel = descriptor?.defaultModel ?? ""
        draftAPIKey = ""
        availableModels = descriptor?.suggestedModels ?? []
    }

    func handleKindChanged(to newKind: ProviderKind) {
        let oldDescriptor = ProviderRegistry.descriptor(for: draftKind)
        draftKind = newKind
        let newDescriptor = ProviderRegistry.descriptor(for: newKind)

        if isEditingNewProvider || draftDisplayName.isEmpty || draftDisplayName == oldDescriptor?.displayName {
            draftDisplayName = newDescriptor?.displayName ?? draftDisplayName
        }
        if draftBaseURL.isEmpty || draftBaseURL == oldDescriptor?.defaultBaseURL {
            draftBaseURL = newDescriptor?.defaultBaseURL ?? ""
        }
        if draftDefaultModel.isEmpty || draftDefaultModel == oldDescriptor?.defaultModel {
            draftDefaultModel = newDescriptor?.defaultModel ?? ""
        }
        availableModels = newDescriptor?.suggestedModels ?? []
        connectionTestState = .idle
        errorMessage = nil
    }

    @discardableResult
    func saveCurrentProvider() async -> ProviderConfig? {
        errorMessage = nil
        statusNotice = nil

        let trimmedName = draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "Display name cannot be empty."
            return nil
        }

        let descriptor = ProviderRegistry.descriptor(for: draftKind)
        let resolvedBaseURL: String
        if descriptor?.supportsCustomBaseURL == true {
            let trimmedURL = draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                _ = try OpenAIWireClient.normalizeBaseURL(trimmedURL)
                resolvedBaseURL = trimmedURL
            } catch let appError as AppError {
                errorMessage = appError.localizedDescription
                return nil
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        } else {
            let trimmedURL = draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedBaseURL = trimmedURL.isEmpty ? (descriptor?.defaultBaseURL ?? "") : trimmedURL
        }

        let trimmedModel = draftDefaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = selectedProviderID.flatMap { id in providers.first(where: { $0.id == id }) }
        let now = Date()

        let config = ProviderConfig(
            id: existing?.id ?? UUID(),
            displayName: trimmedName,
            kind: draftKind,
            baseURL: resolvedBaseURL,
            defaultModel: trimmedModel,
            cachedModels: mergeModels(fetched: availableModels, currentModel: trimmedModel, descriptor: descriptor),
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )

        do {
            let replacement = draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !replacement.isEmpty {
                try keychain.saveAPIKey(replacement, for: config.id)
            } else if removeSavedKey {
                try keychain.deleteAPIKey(for: config.id)
            } else if existing != nil {
                try validateSavedKeyDestination(config)
            }
        } catch let appError as AppError {
            errorMessage = appError.localizedDescription
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }

        await chatViewModel?.upsertProvider(config)
        isEditingNewProvider = false
        selectedProviderID = config.id
        draftAPIKey = ""
        removeSavedKey = false
        hasSavedKey = keychain.hasAPIKey(for: config.id)
        statusNotice = "Saved \"\(config.displayName)\"."
        return config
    }

    func deleteProvider(id: UUID) async {
        await chatViewModel?.removeProvider(id: id)
        if selectedProviderID == id {
            if let firstRemaining = providers.first {
                selectProvider(firstRemaining)
            } else {
                beginNewProvider(kind: .anthropic)
            }
        }
    }

    func testConnection() async {
        errorMessage = nil
        statusNotice = nil
        connectionTestState = .testing

        let draftConfig = buildDraftConfigForNetworkCheck()
        do {
            let keyToUse = try connectionKey(for: draftConfig)
            let descriptor = ProviderRegistry.descriptor(for: draftConfig.kind)
            if descriptor?.requiresAPIKey == true && keyToUse.isEmpty {
                throw AppError.missingAPIKey(providerName: draftConfig.displayName)
            }

            let provider = try ProviderRegistry.makeProvider(
                for: draftConfig,
                apiKey: keyToUse.isEmpty ? nil : keyToUse,
                session: urlSession
            )

            do {
                let models = try await provider.listModels()
                let merged = mergeModels(fetched: models, currentModel: draftDefaultModel, descriptor: descriptor)
                availableModels = merged
                if draftDefaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let first = models.first {
                    draftDefaultModel = first
                }
                connectionTestState = .success(message: "Connected (\(models.count) models listed)")
                await persistFetchedModelsIfSaved(models)
            } catch let appError as AppError {
                // Some custom OpenAI-compatible gateways do not implement GET /models (404).
                // If a model is specified, fall back to a minimal streaming check against /chat/completions.
                if draftConfig.kind == .openAICompatible,
                   case .serverError(_, let statusCode, _) = appError,
                   statusCode == 404,
                   !draftConfig.defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let probeMessage = ChatMessage(role: .user, content: "Reply with OK.")
                    let stream = provider.streamChat(
                        messages: [probeMessage],
                        model: draftConfig.defaultModel,
                        systemPrompt: nil
                    )
                    for try await _ in stream {
                        break
                    }
                    connectionTestState = .success(message: "Connected to chat endpoint")
                } else {
                    throw appError
                }
            }
        } catch let appError as AppError {
            connectionTestState = .failure(message: appError.localizedDescription)
        } catch {
            connectionTestState = .failure(message: AppError.fromTransportError(error).localizedDescription)
        }
    }

    func fetchModels() async {
        errorMessage = nil
        isFetchingModels = true
        defer { isFetchingModels = false }

        let draftConfig = buildDraftConfigForNetworkCheck()
        do {
            let keyToUse = try connectionKey(for: draftConfig)
            let descriptor = ProviderRegistry.descriptor(for: draftConfig.kind)
            if descriptor?.requiresAPIKey == true && keyToUse.isEmpty {
                throw AppError.missingAPIKey(providerName: draftConfig.displayName)
            }

            let provider = try ProviderRegistry.makeProvider(
                for: draftConfig,
                apiKey: keyToUse.isEmpty ? nil : keyToUse,
                session: urlSession
            )
            let models = try await provider.listModels()
            availableModels = mergeModels(fetched: models, currentModel: draftDefaultModel, descriptor: descriptor)
            if draftDefaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let first = models.first {
                draftDefaultModel = first
            }
            statusNotice = "Loaded \(models.count) models from \(draftConfig.displayName)."
            await persistFetchedModelsIfSaved(models)
        } catch let appError as AppError {
            errorMessage = appError.localizedDescription
        } catch {
            errorMessage = AppError.fromTransportError(error).localizedDescription
        }
    }

    func hasKeyInKeychain(for providerID: UUID) -> Bool {
        keychain.hasAPIKey(for: providerID)
    }

    // MARK: - Helpers

    private func validateSavedKeyDestination(_ config: ProviderConfig) throws {
        guard let saved = providers.first(where: { $0.id == config.id }) else { return }
        let previousURL = saved.baseURL.isEmpty ? selectedDescriptor?.defaultBaseURL : saved.baseURL
        if saved.kind != config.kind || previousURL != config.baseURL {
            if hasSavedKey || keychain.hasAPIKey(for: config.id) {
                throw AppError.savedKeyDestinationChanged
            }
        }
    }

    private func connectionKey(for config: ProviderConfig) throws -> String {
        let typed = draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.isEmpty, !removeSavedKey, selectedProviderID != nil else { return typed }
        try validateSavedKeyDestination(config)
        return try keychain.loadAPIKey(for: config.id) ?? ""
    }

    private func loadDraft(from config: ProviderConfig) {
        draftKind = config.kind
        draftDisplayName = config.displayName
        draftBaseURL = config.baseURL
        draftDefaultModel = config.defaultModel
        draftAPIKey = ""
        removeSavedKey = false
        hasSavedKey = keychain.hasAPIKey(for: config.id)

        let descriptor = ProviderRegistry.descriptor(for: config.kind)
        availableModels = mergeModels(fetched: config.cachedModels, currentModel: config.defaultModel, descriptor: descriptor)
        connectionTestState = .idle
        statusNotice = nil
        errorMessage = nil
    }

    private func buildDraftConfigForNetworkCheck() -> ProviderConfig {
        let descriptor = ProviderRegistry.descriptor(for: draftKind)
        let name = draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProviderConfig(
            id: selectedProviderID ?? UUID(),
            displayName: name.isEmpty ? (descriptor?.displayName ?? "Provider") : name,
            kind: draftKind,
            baseURL: url.isEmpty ? (descriptor?.defaultBaseURL ?? "") : url,
            defaultModel: draftDefaultModel.trimmingCharacters(in: .whitespacesAndNewlines),
            cachedModels: availableModels
        )
    }

    private func persistFetchedModelsIfSaved(_ models: [String]) async {
        guard let id = selectedProviderID,
              var saved = providers.first(where: { $0.id == id })
        else { return }
        saved.cachedModels = models
        saved.updatedAt = Date()
        await chatViewModel?.upsertProvider(saved)
    }

    private func mergeModels(
        fetched: [String],
        currentModel: String,
        descriptor: ProviderDescriptor?
    ) -> [String] {
        var seen = Set<String>()
        var merged: [String] = []
        let candidates = fetched + (descriptor?.suggestedModels ?? []) + [currentModel]
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                merged.append(trimmed)
            }
        }
        return merged
    }
}
