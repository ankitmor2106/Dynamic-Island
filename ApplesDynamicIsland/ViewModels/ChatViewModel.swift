import Foundation
import Observation

@Observable
@MainActor
final class ChatViewModel {
    var conversations: [Conversation] = []
    var selectedConversationID: UUID?
    var providers: [ProviderConfig] = []

    /// Draft composer text keyed by conversation ID (plus a fallback key for empty state).
    private var draftsByConversationID: [UUID: String] = [:]
    var emptyStateDraft: String = ""
    var preferredProviderID: UUID?
    var preferredModel: String = ""

    /// Active streaming tasks keyed by conversation ID so switching conversations does not kill an active stream.
    private var streamingTasks: [UUID: Task<Void, Never>] = [:]
    var streamingConversationIDs: Set<UUID> = []

    var activeError: AppError?
    var isImportingDocument: Bool = false
    var isLoadingModels: Bool = false
    var shouldFocusComposerTrigger: Int = 0
    var showDocumentImporter: Bool = false

    private let storage: StorageServicing
    private let keychain: KeychainStoring
    private let documentExtractor: DocumentExtracting
    private let urlSession: URLSession

    init(
        storage: StorageServicing = StorageService.shared,
        keychain: KeychainStoring = KeychainService.shared,
        documentExtractor: DocumentExtracting = DocumentExtractor(),
        urlSession: URLSession = ProviderHTTPClient.sharedSession
    ) {
        self.storage = storage
        self.keychain = keychain
        self.documentExtractor = documentExtractor
        self.urlSession = urlSession
    }

    var selectedConversation: Conversation? {
        guard let id = selectedConversationID else { return nil }
        return conversations.first { $0.id == id }
    }

    var composerText: String {
        get {
            guard let id = selectedConversationID else { return emptyStateDraft }
            return draftsByConversationID[id] ?? ""
        }
        set {
            guard let id = selectedConversationID else {
                emptyStateDraft = newValue
                return
            }
            draftsByConversationID[id] = newValue
        }
    }

    var isCurrentConversationStreaming: Bool {
        guard let id = selectedConversationID else { return false }
        return streamingConversationIDs.contains(id)
    }

    func isStreaming(conversationID: UUID) -> Bool {
        streamingConversationIDs.contains(conversationID)
    }

    // MARK: - Lifecycle

    func loadInitialData() async {
        do {
            let loadedProviders = try await storage.loadProviders()
            let loadedConversations = try await storage.loadConversations()

            providers = loadedProviders
            conversations = loadedConversations.sorted { $0.updatedAt > $1.updatedAt }

            // Start fresh without inheriting the last conversation's history or file.
            if selectedConversationID == nil, preferredProviderID == nil,
               let latest = conversations.first,
               let providerID = latest.providerConfigID,
               providers.contains(where: { $0.id == providerID }) {
                preferredProviderID = providerID
                preferredModel = latest.model
            }
        } catch let appError as AppError {
            activeError = appError
        } catch {
            activeError = AppError.storageError(message: error.localizedDescription)
        }
    }

    // MARK: - Provider Synchronization

    func upsertProvider(_ config: ProviderConfig) async {
        if let index = providers.firstIndex(where: { $0.id == config.id }) {
            providers[index] = config
        } else {
            providers.append(config)
        }

        // Bind any conversation that has no provider yet to this newly added provider.
        for index in conversations.indices {
            if conversations[index].providerConfigID == nil {
                conversations[index].providerConfigID = config.id
                conversations[index].providerDisplayNameSnapshot = config.displayName
                if conversations[index].model.isEmpty {
                    conversations[index].model = resolvedDefaultModel(for: config)
                }
                let updated = conversations[index]
                try? await storage.saveConversation(updated)
            } else if conversations[index].providerConfigID == config.id {
                conversations[index].providerDisplayNameSnapshot = config.displayName
            }
        }

        await persistProviders()
    }

    func removeProvider(id: UUID) async {
        providers.removeAll { $0.id == id }
        try? keychain.deleteAPIKey(for: id)
        await persistProviders()
    }

    private func persistProviders() async {
        do {
            try await storage.saveProviders(providers)
        } catch let appError as AppError {
            activeError = appError
        } catch {
            activeError = AppError.storageError(message: error.localizedDescription)
        }
    }

    func resolvedProvider(for conversation: Conversation?) -> ProviderConfig? {
        if let conversation,
           let id = conversation.providerConfigID,
           let match = providers.first(where: { $0.id == id }) {
            return match
        }
        if let preferredProviderID,
           let match = providers.first(where: { $0.id == preferredProviderID }) {
            return match
        }
        return providers.first
    }

    func activeModel(for conversation: Conversation?) -> String {
        if let conversation, !conversation.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return conversation.model
        }
        if !preferredModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return preferredModel
        }
        return resolvedProvider(for: conversation).map(resolvedDefaultModel(for:)) ?? ""
    }

    func availableModels(for provider: ProviderConfig?) -> [String] {
        guard let provider else { return [] }
        let descriptorModels = ProviderRegistry.descriptor(for: provider.kind)?.suggestedModels ?? []
        var seen = Set<String>()
        var combined: [String] = []

        for model in [provider.defaultModel] + provider.cachedModels + descriptorModels {
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                combined.append(trimmed)
            }
        }
        return combined
    }

    private func resolvedDefaultModel(for provider: ProviderConfig) -> String {
        let trimmed = provider.defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let firstCached = provider.cachedModels.first, !firstCached.isEmpty {
            return firstCached
        }
        return ProviderRegistry.descriptor(for: provider.kind)?.defaultModel ?? ""
    }

    func refreshModelsForSelectedConversation() async {
        guard let provider = resolvedProvider(for: selectedConversation) else { return }

        isLoadingModels = true
        defer { isLoadingModels = false }

        do {
            let apiKey = try keychain.loadAPIKey(for: provider.id)
            let client = try ProviderRegistry.makeProvider(for: provider, apiKey: apiKey, session: urlSession)
            let fetched = try await client.listModels()

            if let index = providers.firstIndex(where: { $0.id == provider.id }) {
                providers[index].cachedModels = fetched
                providers[index].updatedAt = Date()
                if providers[index].defaultModel.isEmpty, let first = fetched.first {
                    providers[index].defaultModel = first
                }
                await persistProviders()
            }
        } catch let appError as AppError {
            activeError = appError
        } catch {
            activeError = AppError.fromTransportError(error)
        }
    }

    // MARK: - Conversation Management

    // Keep an untouched chat out of history until a message or file is added.
    func startFreshChat() {
        if selectedConversationID == nil && !emptyStateDraft.isEmpty {
            _ = createNewConversation()
        }
        if let chat = selectedConversation, let provider = resolvedProvider(for: chat) {
            preferredProviderID = provider.id
            preferredModel = activeModel(for: chat)
        }
        selectedConversationID = nil
        shouldFocusComposerTrigger += 1
    }

    @discardableResult
    func createNewConversation(attaching initialDraft: String? = nil) -> Conversation {
        let defaultProvider = resolvedProvider(for: selectedConversation)
        let candidateModel = activeModel(for: selectedConversation)
        let defaultModel = candidateModel.isEmpty
            ? (defaultProvider.map(resolvedDefaultModel(for:)) ?? "")
            : candidateModel

        let conversation = Conversation(
            title: Conversation.defaultTitle,
            messages: [],
            providerConfigID: defaultProvider?.id,
            providerDisplayNameSnapshot: defaultProvider?.displayName,
            model: defaultModel
        )

        conversations.insert(conversation, at: 0)
        selectedConversationID = conversation.id
        if let initialDraft {
            draftsByConversationID[conversation.id] = initialDraft
        } else if !emptyStateDraft.isEmpty {
            draftsByConversationID[conversation.id] = emptyStateDraft
            emptyStateDraft = ""
        }
        shouldFocusComposerTrigger += 1

        Task {
            try? await storage.saveConversation(conversation)
        }
        return conversation
    }

    func renameConversation(id: UUID, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == id })
        else { return }

        conversations[index].title = trimmed
        conversations[index].updatedAt = Date()
        let updated = conversations[index]
        Task {
            try? await storage.saveConversation(updated)
        }
    }

    func deleteConversation(id: UUID) {
        stopStreaming(conversationID: id)
        conversations.removeAll { $0.id == id }
        draftsByConversationID.removeValue(forKey: id)

        if selectedConversationID == id {
            selectedConversationID = conversations.first?.id
        }

        Task {
            try? await storage.deleteConversation(id: id)
        }
    }

    func selectProvider(_ provider: ProviderConfig, model: String? = nil, for conversationID: UUID?) {
        let chosenModel = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetModel = (chosenModel?.isEmpty == false) ? chosenModel! : resolvedDefaultModel(for: provider)

        preferredProviderID = provider.id
        preferredModel = targetModel

        guard let conversationID,
              let index = conversations.firstIndex(where: { $0.id == conversationID })
        else { return }

        conversations[index].providerConfigID = provider.id
        conversations[index].providerDisplayNameSnapshot = provider.displayName
        conversations[index].model = targetModel
        conversations[index].updatedAt = Date()

        let updated = conversations[index]
        Task {
            try? await storage.saveConversation(updated)
        }
    }

    func selectModel(_ model: String, for conversationID: UUID?) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        preferredModel = trimmed

        guard let conversationID,
              let index = conversations.firstIndex(where: { $0.id == conversationID })
        else { return }

        conversations[index].model = trimmed
        conversations[index].updatedAt = Date()

        let updated = conversations[index]
        Task {
            try? await storage.saveConversation(updated)
        }
    }

    // MARK: - Optional attachment

    func attachDocument(from url: URL, to conversationID: UUID? = nil) async {
        let targetID: UUID
        if let conversationID {
            targetID = conversationID
        } else if let selectedID = selectedConversationID {
            targetID = selectedID
        } else {
            targetID = createNewConversation().id
        }

        isImportingDocument = true
        defer { isImportingDocument = false }

        let extractor = documentExtractor
        do {
            let document = try await Task.detached(priority: .userInitiated) {
                try extractor.extractDocument(from: url)
            }.value

            guard let index = conversations.firstIndex(where: { $0.id == targetID }) else { return }
            conversations[index].attachedDocument = document
            conversations[index].updatedAt = Date()
            if conversations[index].title == Conversation.defaultTitle {
                let baseName = url.deletingPathExtension().lastPathComponent
                if !baseName.isEmpty {
                    conversations[index].title = baseName
                }
            }
            let updated = conversations[index]
            try await storage.saveConversation(updated)
        } catch let appError as AppError {
            activeError = appError
        } catch {
            activeError = AppError.documentImportFailed(reason: error.localizedDescription)
        }
    }

    func removeDocument(from conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[index].attachedDocument = nil
        conversations[index].updatedAt = Date()
        let updated = conversations[index]
        Task {
            try? await storage.saveConversation(updated)
        }
    }

    // MARK: - Chat Sending, Streaming, Stop, Regenerate

    func sendCurrentMessage() {
        let targetID: UUID
        let prompt: String

        if let selectedID = selectedConversationID {
            targetID = selectedID
            prompt = (draftsByConversationID[selectedID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            prompt = emptyStateDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { return }
            guard !providers.isEmpty else {
                activeError = .providerNotConfigured
                return
            }
            targetID = createNewConversation().id
        }

        guard !prompt.isEmpty else { return }
        guard !isStreaming(conversationID: targetID) else { return }

        guard let convIndex = conversations.firstIndex(where: { $0.id == targetID }) else { return }
        guard let providerConfig = resolvedProvider(for: conversations[convIndex]) else {
            activeError = .providerNotConfigured
            return
        }

        draftsByConversationID[targetID] = ""
        activeError = nil

        if conversations[convIndex].providerConfigID == nil {
            conversations[convIndex].providerConfigID = providerConfig.id
            conversations[convIndex].providerDisplayNameSnapshot = providerConfig.displayName
        }

        if conversations[convIndex].model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            conversations[convIndex].model = resolvedDefaultModel(for: providerConfig)
        }

        if conversations[convIndex].title == Conversation.defaultTitle,
           !conversations[convIndex].messages.contains(where: { $0.role == .user }) {
            conversations[convIndex].title = Conversation.generatedTitle(from: prompt)
        }

        let userMessage = ChatMessage(role: .user, content: prompt)
        conversations[convIndex].messages.append(userMessage)
        conversations[convIndex].updatedAt = Date()
        moveConversationToTop(id: targetID)

        startStreamingReply(for: targetID)
    }

    func regenerate(messageID: UUID, in conversationID: UUID) {
        stopStreaming(conversationID: conversationID)
        guard let convIndex = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        guard let msgIndex = conversations[convIndex].messages.lastIndex(where: { $0.id == messageID }) else { return }

        if conversations[convIndex].messages[msgIndex].role == .assistant {
            conversations[convIndex].messages.removeSubrange(msgIndex...)
        } else if msgIndex + 1 < conversations[convIndex].messages.count {
            conversations[convIndex].messages.removeSubrange((msgIndex + 1)...)
        }

        guard conversations[convIndex].messages.contains(where: { $0.role == .user }) else { return }
        conversations[convIndex].updatedAt = Date()
        startStreamingReply(for: conversationID)
    }

    func regenerateLastResponse() {
        guard let conversation = selectedConversation else { return }
        if let lastAssistant = conversation.messages.last(where: { $0.role == .assistant }) {
            regenerate(messageID: lastAssistant.id, in: conversation.id)
        } else if let lastUser = conversation.messages.last(where: { $0.role == .user }) {
            regenerate(messageID: lastUser.id, in: conversation.id)
        }
    }

    func stopStreaming(conversationID: UUID? = nil) {
        let targetID = conversationID ?? selectedConversationID
        guard let targetID else { return }

        streamingTasks[targetID]?.cancel()
        streamingTasks.removeValue(forKey: targetID)
        streamingConversationIDs.remove(targetID)

        if let convIndex = conversations.firstIndex(where: { $0.id == targetID }),
           let lastIndex = conversations[convIndex].messages.indices.last,
           conversations[convIndex].messages[lastIndex].role == .assistant {
            conversations[convIndex].messages[lastIndex].isStopped = true
            conversations[convIndex].updatedAt = Date()
            let updated = conversations[convIndex]
            Task {
                try? await storage.saveConversation(updated)
            }
        }
    }

    private func startStreamingReply(for conversationID: UUID) {
        guard let convIndex = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        guard let providerConfig = resolvedProvider(for: conversations[convIndex]) else {
            activeError = .providerNotConfigured
            return
        }

        let model = conversations[convIndex].model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? resolvedDefaultModel(for: providerConfig)
            : conversations[convIndex].model

        let assistantMessageID = UUID()
        let assistantPlaceholder = ChatMessage(
            id: assistantMessageID,
            role: .assistant,
            content: "",
            providerName: providerConfig.displayName,
            modelName: model
        )
        conversations[convIndex].messages.append(assistantPlaceholder)
        let historyToSend = Array(conversations[convIndex].messages.dropLast())
            .filter { $0.errorMessage == nil || !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let systemPrompt = conversations[convIndex].attachedDocument?.systemPrompt

        let snapshotToSave = conversations[convIndex]
        Task {
            try? await storage.saveConversation(snapshotToSave)
        }

        streamingConversationIDs.insert(conversationID)

        let task = Task { @MainActor [weak self] in
            guard let self else { return }

            do {
                let apiKey = try self.keychain.loadAPIKey(for: providerConfig.id)
                let descriptor = ProviderRegistry.descriptor(for: providerConfig.kind)
                if descriptor?.requiresAPIKey == true && (apiKey?.isEmpty ?? true) {
                    throw AppError.missingAPIKey(providerName: providerConfig.displayName)
                }
                if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw AppError.missingModel(providerName: providerConfig.displayName)
                }

                let provider = try ProviderRegistry.makeProvider(
                    for: providerConfig,
                    apiKey: apiKey,
                    session: self.urlSession
                )

                let stream = provider.streamChat(
                    messages: historyToSend,
                    model: model,
                    systemPrompt: systemPrompt
                )

                var pendingBuffer = ""
                var lastFlushTime = ContinuousClock.now
                var hasFlushedFirst = false

                for try await token in stream {
                    if Task.isCancelled { break }
                    pendingBuffer += token
                    let now = ContinuousClock.now
                    if !hasFlushedFirst || (now - lastFlushTime) >= .milliseconds(24) {
                        hasFlushedFirst = true
                        lastFlushTime = now
                        self.appendToken(pendingBuffer, toMessageID: assistantMessageID, inConversationID: conversationID)
                        pendingBuffer.removeAll(keepingCapacity: true)
                    }
                }

                if !pendingBuffer.isEmpty {
                    self.appendToken(pendingBuffer, toMessageID: assistantMessageID, inConversationID: conversationID)
                    pendingBuffer.removeAll(keepingCapacity: false)
                }

                if Task.isCancelled {
                    self.markStopped(messageID: assistantMessageID, inConversationID: conversationID)
                } else {
                    self.touchConversation(id: conversationID)
                }
            } catch is CancellationError {
                self.markStopped(messageID: assistantMessageID, inConversationID: conversationID)
            } catch let appError as AppError {
                self.applyError(appError, toMessageID: assistantMessageID, inConversationID: conversationID)
            } catch {
                let mapped = AppError.fromTransportError(error)
                self.applyError(mapped, toMessageID: assistantMessageID, inConversationID: conversationID)
            }

            self.streamingTasks.removeValue(forKey: conversationID)
            self.streamingConversationIDs.remove(conversationID)

            if let updated = self.conversations.first(where: { $0.id == conversationID }) {
                try? await self.storage.saveConversation(updated)
            }
        }

        streamingTasks[conversationID] = task
    }

    private func appendToken(_ token: String, toMessageID messageID: UUID, inConversationID conversationID: UUID) {
        guard let convIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let msgIndex = conversations[convIndex].messages.lastIndex(where: { $0.id == messageID })
        else { return }

        conversations[convIndex].messages[msgIndex].content += token
    }

    private func touchConversation(id: UUID) {
        guard let convIndex = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[convIndex].updatedAt = Date()
    }

    private func markStopped(messageID: UUID, inConversationID conversationID: UUID) {
        guard let convIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let msgIndex = conversations[convIndex].messages.lastIndex(where: { $0.id == messageID })
        else { return }

        conversations[convIndex].messages[msgIndex].isStopped = true
        conversations[convIndex].updatedAt = Date()
    }

    private func applyError(_ error: AppError, toMessageID messageID: UUID, inConversationID conversationID: UUID) {
        guard let convIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let msgIndex = conversations[convIndex].messages.lastIndex(where: { $0.id == messageID })
        else { return }

        let messageText = error.localizedDescription
        let suggestion = error.recoverySuggestion
        conversations[convIndex].messages[msgIndex].errorMessage =
            suggestion.map { "\(messageText) \($0)" } ?? messageText
        conversations[convIndex].updatedAt = Date()
    }

    private func moveConversationToTop(id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }), index > 0 else { return }
        let conv = conversations.remove(at: index)
        conversations.insert(conv, at: 0)
    }
}
