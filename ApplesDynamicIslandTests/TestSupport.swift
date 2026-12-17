import Foundation
@testable import ApplesDynamicIsland

/// In-memory Keychain test double so unit tests never touch the user's macOS Keychain.
final class MockKeychainStore: KeychainStoring, @unchecked Sendable {
    private var storage: [UUID: String] = [:]
    private var reads = 0
    var readCount: Int { lock.withLock { reads } }
    private let lock = NSLock()

    func saveAPIKey(_ key: String, for providerID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            storage.removeValue(forKey: providerID)
        } else {
            storage[providerID] = trimmed
        }
    }

    func loadAPIKey(for providerID: UUID) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        reads += 1
        return storage[providerID]
    }

    func deleteAPIKey(for providerID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: providerID)
    }

    func hasAPIKey(for providerID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage[providerID]?.isEmpty == false
    }
}

/// URLProtocol mock supporting both JSON `data(for:)` and streaming `bytes(for:)`.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias RequestHandler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handlers: [String: RequestHandler] = [:]

    static func registerHandler(forHost host: String, handler: @escaping RequestHandler) {
        lock.lock()
        defer { lock.unlock() }
        handlers[host] = handler
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let host = request.url?.host ?? ""
        Self.lock.lock()
        let handler = Self.handlers[host]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }

        do {
            var enrichedRequest = request
            if enrichedRequest.httpBody == nil, let stream = request.httpBodyStream {
                enrichedRequest.httpBody = readStream(stream)
            }
            let (response, data) = try handler(enrichedRequest)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                // Deliver in small chunks to exercise streaming parsing
                let chunkSize = 17
                var offset = 0
                while offset < data.count {
                    let end = min(offset + chunkSize, data.count)
                    client?.urlProtocol(self, didLoad: data[offset..<end])
                    offset = end
                }
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private func readStream(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 1024)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }
}
