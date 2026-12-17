import Foundation

protocol StorageServicing: Sendable {
    func loadProviders() async throws -> [ProviderConfig]
    func saveProviders(_ providers: [ProviderConfig]) async throws
    func loadConversations() async throws -> [Conversation]
    func saveConversation(_ conversation: Conversation) async throws
    func deleteConversation(id: UUID) async throws
}

/// Persists provider metadata (never API keys) and conversations as JSON files
/// inside Application Support/SyllabusChat/.
actor StorageService: StorageServicing {
    static let shared = StorageService()

    private let baseDirectory: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(baseDirectory: URL? = nil, fileManager: FileManager = .default) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.baseDirectory = appSupport.appendingPathComponent("SyllabusChat", isDirectory: true)
        }
        self.fileManager = fileManager

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)

            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: string) {
                return date
            }

            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: string) {
                return date
            }

            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(string)")
        }
        self.decoder = decoder
    }

    private var providersFileURL: URL {
        baseDirectory.appendingPathComponent("providers.json", isDirectory: false)
    }

    private var conversationsDirectoryURL: URL {
        baseDirectory.appendingPathComponent("conversations", isDirectory: true)
    }

    private func conversationFileURL(for id: UUID) -> URL {
        conversationsDirectoryURL.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
    }

    private func ensureDirectoriesExist() throws {
        do {
            try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: conversationsDirectoryURL, withIntermediateDirectories: true)
        } catch {
            throw AppError.storageError(message: "Failed to prepare storage directory: \(error.localizedDescription)")
        }
    }

    func loadProviders() async throws -> [ProviderConfig] {
        try ensureDirectoriesExist()
        guard fileManager.fileExists(atPath: providersFileURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: providersFileURL)
            return try decoder.decode([ProviderConfig].self, from: data)
        } catch {
            throw AppError.storageError(message: "Failed to load saved providers: \(error.localizedDescription)")
        }
    }

    func saveProviders(_ providers: [ProviderConfig]) async throws {
        try ensureDirectoriesExist()
        do {
            let data = try encoder.encode(providers)
            try data.write(to: providersFileURL, options: .atomic)
        } catch {
            throw AppError.storageError(message: "Failed to save providers: \(error.localizedDescription)")
        }
    }

    func loadConversations() async throws -> [Conversation] {
        try ensureDirectoriesExist()
        let fileURLs: [URL]
        do {
            fileURLs = try fileManager.contentsOfDirectory(
                at: conversationsDirectoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw AppError.storageError(message: "Failed to list conversations: \(error.localizedDescription)")
        }

        var loaded: [Conversation] = []
        for url in fileURLs where url.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: url),
               let conversation = try? decoder.decode(Conversation.self, from: data) {
                loaded.append(conversation)
            }
        }
        return loaded.sorted { $0.updatedAt > $1.updatedAt }
    }

    func saveConversation(_ conversation: Conversation) async throws {
        try ensureDirectoriesExist()
        do {
            let data = try encoder.encode(conversation)
            try data.write(to: conversationFileURL(for: conversation.id), options: .atomic)
        } catch {
            throw AppError.storageError(message: "Failed to save conversation: \(error.localizedDescription)")
        }
    }

    func deleteConversation(id: UUID) async throws {
        try ensureDirectoriesExist()
        let fileURL = conversationFileURL(for: id)
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        do {
            try fileManager.removeItem(at: fileURL)
        } catch {
            throw AppError.storageError(message: "Failed to delete conversation: \(error.localizedDescription)")
        }
    }
}
