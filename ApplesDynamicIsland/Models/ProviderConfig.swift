import Foundation

/// Extensible provider identifier. New providers define a static `ProviderKind`
/// constant in their own file and register a `ProviderDescriptor` in `ProviderRegistry`.
struct ProviderKind: RawRepresentable, Codable, Hashable, Identifiable, Sendable {
    let rawValue: String
    var id: String { rawValue }

    init(rawValue: String) {
        self.rawValue = rawValue
    }
}

/// Persisted configuration for an AI provider.
/// API keys are intentionally excluded and stored solely in the macOS Keychain.
struct ProviderConfig: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var displayName: String
    var kind: ProviderKind
    var baseURL: String
    var defaultModel: String
    var cachedModels: [String]
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        displayName: String,
        kind: ProviderKind,
        baseURL: String = "",
        defaultModel: String = "",
        cachedModels: [String] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.baseURL = baseURL
        self.defaultModel = defaultModel
        self.cachedModels = cachedModels
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, kind, baseURL, defaultModel, cachedModels, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        kind = try container.decode(ProviderKind.self, forKey: .kind)
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        defaultModel = try container.decodeIfPresent(String.self, forKey: .defaultModel) ?? ""
        cachedModels = try container.decodeIfPresent([String].self, forKey: .cachedModels) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}
