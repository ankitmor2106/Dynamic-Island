import Foundation

/// Protocol implemented by every AI backend provider.
/// Adding a new provider only requires implementing this protocol in a new file
/// under `Providers/` and registering its `ProviderDescriptor` in `ProviderRegistry`.
protocol ChatProvider: Sendable {
    func streamChat(
        messages: [ChatMessage],
        model: String,
        systemPrompt: String?
    ) -> AsyncThrowingStream<String, Error>

    func listModels() async throws -> [String]
}

/// Declarative metadata and factory for registering a `ChatProvider` implementation.
struct ProviderDescriptor: Identifiable, Sendable {
    let kind: ProviderKind
    var id: String { kind.rawValue }
    let displayName: String
    let subtitle: String
    let requiresAPIKey: Bool
    let supportsCustomBaseURL: Bool
    let defaultBaseURL: String
    let baseURLPlaceholder: String
    let apiKeyPlaceholder: String
    let defaultModel: String
    let suggestedModels: [String]
    let makeProvider: @Sendable (ProviderConfig, String?, URLSession) -> any ChatProvider
}

/// Central registry of all built-in and custom AI providers.
enum ProviderRegistry {
    /// Register new providers by appending their descriptor here.
    static let allDescriptors: [ProviderDescriptor] = [
        AnthropicProvider.descriptor,
        OpenAIProvider.descriptor,
        GeminiProvider.descriptor,
        OpenAICompatibleProvider.descriptor
    ]

    static func descriptor(for kind: ProviderKind) -> ProviderDescriptor? {
        allDescriptors.first { $0.kind == kind }
    }

    static func makeProvider(
        for config: ProviderConfig,
        apiKey: String?,
        session: URLSession = ProviderHTTPClient.sharedSession
    ) throws -> any ChatProvider {
        guard let descriptor = descriptor(for: config.kind) else {
            throw AppError.providerNotConfigured
        }
        return descriptor.makeProvider(config, apiKey, session)
    }
}

/// Shared URLSession request, JSON, and SSE streaming utilities used across providers.
enum ProviderHTTPClient {
    /// Pre-configured session tuned for low-latency SSE streaming without disk cache overhead.
    static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config)
    }()

    static func performJSONRequest(
        _ request: URLRequest,
        providerName: String,
        requestedModel: String? = nil,
        session: URLSession
    ) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                throw CancellationError()
            }
            throw AppError.fromTransportError(error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.networkFailure(message: "Received an invalid response from \(providerName).")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            let retryAfter = httpResponse.value(forHTTPHeaderField: "Retry-After")
            throw AppError.fromHTTPResponse(
                providerName: providerName,
                statusCode: httpResponse.statusCode,
                bodyData: data,
                retryAfterHeader: retryAfter,
                requestedModel: requestedModel
            )
        }

        return data
    }

    static func streamSSE(
        request: URLRequest,
        providerName: String,
        requestedModel: String,
        session: URLSession,
        handleEvent: @escaping @Sendable (SSEEvent, AsyncThrowingStream<String, Error>.Continuation) throws -> Bool
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)

                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw AppError.networkFailure(message: "Invalid response from \(providerName).")
                    }

                    guard (200..<300).contains(httpResponse.statusCode) else {
                        let errorBody = try await readErrorBody(from: bytes)
                        let retryAfter = httpResponse.value(forHTTPHeaderField: "Retry-After")
                        throw AppError.fromHTTPResponse(
                            providerName: providerName,
                            statusCode: httpResponse.statusCode,
                            bodyData: errorBody,
                            retryAfterHeader: retryAfter,
                            requestedModel: requestedModel
                        )
                    }

                    var parser = SSEStreamParser()
                    var chunkBuffer: [UInt8] = []
                    chunkBuffer.reserveCapacity(1024)

                    for try await byte in bytes {
                        if Task.isCancelled {
                            continuation.finish()
                            return
                        }
                        chunkBuffer.append(byte)
                        // Flush immediately on line endings for instant token delivery; batch mid-line reads up to 1 KB.
                        if byte == 0x0A || byte == 0x0D || chunkBuffer.count >= 1024 {
                            let events = parser.feed(chunkBuffer)
                            chunkBuffer.removeAll(keepingCapacity: true)
                            for event in events {
                                let shouldStop = try handleEvent(event, continuation)
                                if shouldStop {
                                    continuation.finish()
                                    return
                                }
                            }
                        }
                    }

                    if !chunkBuffer.isEmpty {
                        for event in parser.feed(chunkBuffer) {
                            let shouldStop = try handleEvent(event, continuation)
                            if shouldStop {
                                continuation.finish()
                                return
                            }
                        }
                    }

                    for event in parser.finish() {
                        let shouldStop = try handleEvent(event, continuation)
                        if shouldStop {
                            break
                        }
                    }

                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let urlError as URLError where urlError.code == .cancelled {
                    continuation.finish()
                } catch let appError as AppError {
                    continuation.finish(throwing: appError)
                } catch {
                    continuation.finish(throwing: AppError.fromTransportError(error))
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    private static func readErrorBody(from bytes: URLSession.AsyncBytes, maxBytes: Int = 65_536) async throws -> Data {
        var collected = Data()
        for try await byte in bytes {
            collected.append(byte)
            if collected.count >= maxBytes {
                break
            }
        }
        return collected
    }
}
