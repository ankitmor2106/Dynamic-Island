import Foundation

enum MessageRole: String, Codable, Sendable, CaseIterable {
    case user
    case assistant
    case system
}

struct ChatMessage: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var role: MessageRole
    var content: String
    var createdAt: Date
    var providerName: String?
    var modelName: String?
    var errorMessage: String?
    var isStopped: Bool

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        createdAt: Date = Date(),
        providerName: String? = nil,
        modelName: String? = nil,
        errorMessage: String? = nil,
        isStopped: Bool = false
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.providerName = providerName
        self.modelName = modelName
        self.errorMessage = errorMessage
        self.isStopped = isStopped
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, content, createdAt, providerName, modelName, errorMessage, isStopped
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        role = try container.decode(MessageRole.self, forKey: .role)
        content = try container.decode(String.self, forKey: .content)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        providerName = try container.decodeIfPresent(String.self, forKey: .providerName)
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        isStopped = try container.decodeIfPresent(Bool.self, forKey: .isStopped) ?? false
    }
}
