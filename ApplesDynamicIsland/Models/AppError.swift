import Foundation

/// User-facing error types mapped across network, authentication, rate-limiting,
/// context overflow, document import, Keychain, and persistence layers.
enum AppError: LocalizedError, Equatable, Sendable {
    case missingAPIKey(providerName: String)
    case invalidAPIKey(providerName: String)
    case rateLimited(providerName: String, retryAfter: String?)
    case contextTooLong(providerName: String, detail: String?)
    case networkFailure(message: String)
    case invalidBaseURL(String)
    case savedKeyDestinationChanged
    case modelNotFound(model: String, providerName: String)
    case missingModel(providerName: String)
    case providerNotConfigured
    case serverError(providerName: String, statusCode: Int, message: String)
    case decodingFailed(detail: String)
    case streamInterrupted(detail: String)
    case documentImportFailed(reason: String)
    case keychainError(status: OSStatus, message: String)
    case storageError(message: String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let providerName):
            return "No API key is configured for \(providerName)."
        case .invalidAPIKey(let providerName):
            return "Authentication failed for \(providerName). Your API key may be invalid or revoked."
        case .rateLimited(let providerName, let retryAfter):
            if let retryAfter, !retryAfter.isEmpty {
                return "\(providerName) rate limit reached. Try again in \(retryAfter)."
            }
            return "\(providerName) rate limit reached. Please wait a moment and try again."
        case .contextTooLong(let providerName, let detail):
            if let detail, !detail.isEmpty {
                return "Message or attached document exceeds \(providerName)'s context limit (\(detail))."
            }
            return "This conversation or attached document is too long for \(providerName)'s selected model."
        case .networkFailure(let message):
            return "Network connection failed: \(message)"
        case .savedKeyDestinationChanged:
            return "Enter a key for the new provider address or remove the saved key."
        case .invalidBaseURL(let urlString):
            return "Invalid base URL: \"\(urlString)\". Enter a valid http:// or https:// URL."
        case .modelNotFound(let model, let providerName):
            return "Model \"\(model)\" was not found on \(providerName)."
        case .missingModel(let providerName):
            return "No model is selected for \(providerName). Choose or type a model name first."
        case .providerNotConfigured:
            return "No AI provider is configured. Open Settings (⌘,) to add a provider and API key."
        case .serverError(let providerName, let statusCode, let message):
            if message.isEmpty {
                return "\(providerName) returned an error (HTTP \(statusCode))."
            }
            return "\(providerName) error (HTTP \(statusCode)): \(message)"
        case .decodingFailed(let detail):
            return "Could not parse response from provider: \(detail)"
        case .streamInterrupted(let detail):
            return "Response stream ended unexpectedly: \(detail)"
        case .documentImportFailed(let reason):
            return "Could not import document: \(reason)"
        case .keychainError(let status, let message):
            return "Keychain error (\(status)): \(message)"
        case .storageError(let message):
            return "Storage error: \(message)"
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .missingAPIKey, .invalidAPIKey, .providerNotConfigured:
            return "Open Settings (⌘,) to check your provider configuration and API key."
        case .rateLimited:
            return "Wait a few seconds before retrying or switch to another provider/model."
        case .contextTooLong:
            return "Remove the attached document, start a new conversation, or pick a larger-context model."
        case .networkFailure, .invalidBaseURL:
            return "Verify your internet connection, firewall, or custom base URL."
        case .modelNotFound, .missingModel:
            return "Select a supported model from the model dropdown or enter a valid model ID."
        default:
            return nil
        }
    }

    /// Maps low-level URLSession errors into friendly `AppError.networkFailure` instances.
    static func fromTransportError(_ error: Error) -> AppError {
        if let appError = error as? AppError {
            return appError
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .dataNotAllowed:
                return .networkFailure(message: "You appear to be offline.")
            case .timedOut:
                return .networkFailure(message: "The request timed out.")
            case .cannotFindHost, .dnsLookupFailed:
                return .networkFailure(message: "Could not reach the server host.")
            case .cannotConnectToHost:
                return .networkFailure(message: "Connection refused by server. If using a local server (e.g. Ollama), ensure it is running.")
            case .networkConnectionLost:
                return .networkFailure(message: "The network connection was lost.")
            case .secureConnectionFailed, .serverCertificateUntrusted:
                return .networkFailure(message: "TLS/SSL secure connection failed.")
            default:
                return .networkFailure(message: urlError.localizedDescription)
            }
        }
        return .networkFailure(message: error.localizedDescription)
    }

    /// Maps HTTP status codes and JSON error payloads from AI providers into user-friendly `AppError`s.
    static func fromHTTPResponse(
        providerName: String,
        statusCode: Int,
        bodyData: Data,
        retryAfterHeader: String? = nil,
        requestedModel: String? = nil
    ) -> AppError {
        let parsed = extractErrorDetails(from: bodyData)
        let message = parsed.message
        let code = parsed.code?.lowercased() ?? ""
        let type = parsed.type?.lowercased() ?? ""
        let status = parsed.status?.lowercased() ?? ""
        let lowerMsg = message.lowercased()

        // Authentication failures (note: Gemini often returns HTTP 400 with API_KEY_INVALID)
        if statusCode == 401 || statusCode == 403
            || type.contains("authentication")
            || type.contains("permission")
            || code.contains("invalid_api_key")
            || code.contains("api_key_invalid")
            || lowerMsg.contains("api key not valid")
            || lowerMsg.contains("invalid api key")
            || lowerMsg.contains("incorrect api key")
            || lowerMsg.contains("invalid x-api-key")
        {
            return .invalidAPIKey(providerName: providerName)
        }

        // Rate limiting / quota exhaustion
        if statusCode == 429
            || type.contains("rate_limit")
            || code.contains("rate_limit")
            || status == "resource_exhausted"
            || lowerMsg.contains("rate limit")
            || lowerMsg.contains("too many requests")
        {
            return .rateLimited(providerName: providerName, retryAfter: retryAfterHeader)
        }

        // Context / token length overflow
        if statusCode == 413
            || code.contains("context_length")
            || code.contains("max_tokens")
            || lowerMsg.contains("context length")
            || lowerMsg.contains("maximum context")
            || lowerMsg.contains("prompt is too long")
            || lowerMsg.contains("too many tokens")
            || lowerMsg.contains("exceeds the maximum number of tokens")
            || lowerMsg.contains("token limit")
            || lowerMsg.contains("request too large")
        {
            return .contextTooLong(providerName: providerName, detail: message.isEmpty ? nil : message)
        }

        // Model not found
        if (statusCode == 404 || code.contains("model_not_found") || lowerMsg.contains("model") && lowerMsg.contains("not found"))
            && requestedModel != nil
        {
            return .modelNotFound(model: requestedModel ?? "", providerName: providerName)
        }

        let fallbackMessage = message.isEmpty
            ? (String(data: bodyData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            : message
        return .serverError(providerName: providerName, statusCode: statusCode, message: fallbackMessage)
    }

    private struct ParsedErrorPayload {
        var message: String = ""
        var type: String?
        var code: String?
        var status: String?
    }

    private static func extractErrorDetails(from data: Data) -> ParsedErrorPayload {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return ParsedErrorPayload()
        }

        // OpenAI / Anthropic / Gemini style: { "error": { "message": ..., "type": ..., "code": ..., "status": ... } }
        if let errorObj = json["error"] as? [String: Any] {
            let message = (errorObj["message"] as? String) ?? ""
            let type = errorObj["type"] as? String
            let status = errorObj["status"] as? String

            var code = errorObj["code"] as? String
            if code == nil, let intCode = errorObj["code"] as? Int {
                code = String(intCode)
            }
            if code == nil, let details = errorObj["details"] as? [[String: Any]] {
                for detail in details {
                    if let reason = detail["reason"] as? String {
                        code = reason
                        break
                    }
                }
            }
            return ParsedErrorPayload(message: message, type: type, code: code, status: status)
        }

        // Fallback flat JSON: { "message": "...", "detail": "..." }
        if let message = (json["message"] as? String) ?? (json["detail"] as? String) {
            return ParsedErrorPayload(message: message, type: nil, code: json["code"] as? String, status: nil)
        }

        return ParsedErrorPayload()
    }
}
