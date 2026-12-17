import Foundation

struct Conversation: Identifiable, Codable, Equatable, Hashable, Sendable {
    static let defaultTitle = "New Chat"

    let id: UUID
    var title: String
    var messages: [ChatMessage]
    var providerConfigID: UUID?
    var providerDisplayNameSnapshot: String?
    var model: String
    var attachedDocument: CourseDocument?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String = Conversation.defaultTitle,
        messages: [ChatMessage] = [],
        providerConfigID: UUID? = nil,
        providerDisplayNameSnapshot: String? = nil,
        model: String = "",
        attachedDocument: CourseDocument? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.messages = messages
        self.providerConfigID = providerConfigID
        self.providerDisplayNameSnapshot = providerDisplayNameSnapshot
        self.model = model
        self.attachedDocument = attachedDocument
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, messages, providerConfigID, providerDisplayNameSnapshot, model, attachedDocument, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? Self.defaultTitle
        messages = try container.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        providerConfigID = try container.decodeIfPresent(UUID.self, forKey: .providerConfigID)
        providerDisplayNameSnapshot = try container.decodeIfPresent(String.self, forKey: .providerDisplayNameSnapshot)
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? ""
        attachedDocument = try container.decodeIfPresent(CourseDocument.self, forKey: .attachedDocument)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    static func generatedTitle(from firstPrompt: String) -> String {
        let collapsed = firstPrompt
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !collapsed.isEmpty else { return defaultTitle }
        let maxLength = 46
        guard collapsed.count > maxLength else { return collapsed }

        let cutoffIndex = collapsed.index(collapsed.startIndex, offsetBy: maxLength)
        let prefix = String(collapsed[..<cutoffIndex])
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            return String(prefix[..<lastSpace]) + "…"
        }
        return prefix + "…"
    }
}
