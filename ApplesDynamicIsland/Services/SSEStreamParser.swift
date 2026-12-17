import Foundation

struct SSEEvent: Equatable, Sendable {
    var event: String?
    var data: String
    var id: String?
}

/// Incremental Server-Sent Events parser operating on raw byte chunks so blank-line
/// delimiters, CRLF/LF line endings, and multi-byte UTF-8 characters split across
/// network reads are preserved faithfully.
struct SSEStreamParser: Sendable {
    private var lineBuffer: [UInt8] = []
    private var isStartOfStream = true
    private var lastByteWasCR = false

    private var currentEventName: String?
    private var currentEventID: String?
    private var dataLines: [String] = []

    init() {}

    mutating func feed(_ byte: UInt8) -> [SSEEvent] {
        var events: [SSEEvent] = []
        processByte(byte, into: &events)
        return events
    }

    mutating func feed<S: Sequence>(_ bytes: S) -> [SSEEvent] where S.Element == UInt8 {
        var events: [SSEEvent] = []
        for byte in bytes {
            processByte(byte, into: &events)
        }
        return events
    }

    mutating func finish() -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !lineBuffer.isEmpty {
            let line = decodeLine(lineBuffer)
            lineBuffer.removeAll(keepingCapacity: false)
            processLine(line, into: &events)
        }
        flushEvent(into: &events)
        return events
    }

    private mutating func processByte(_ byte: UInt8, into events: inout [SSEEvent]) {
        if lastByteWasCR {
            lastByteWasCR = false
            if byte == 0x0A {
                // Swallow LF immediately following CR
                return
            }
        }

        if byte == 0x0D { // \r
            lastByteWasCR = true
            let line = decodeLine(lineBuffer)
            lineBuffer.removeAll(keepingCapacity: true)
            processLine(line, into: &events)
        } else if byte == 0x0A { // \n
            let line = decodeLine(lineBuffer)
            lineBuffer.removeAll(keepingCapacity: true)
            processLine(line, into: &events)
        } else {
            lineBuffer.append(byte)
        }
    }

    private mutating func decodeLine(_ bytes: [UInt8]) -> String {
        var slice = bytes[...]
        if isStartOfStream {
            isStartOfStream = false
            // Strip optional UTF-8 BOM (EF BB BF)
            if slice.count >= 3,
               slice[slice.startIndex] == 0xEF,
               slice[slice.index(after: slice.startIndex)] == 0xBB,
               slice[slice.index(slice.startIndex, offsetBy: 2)] == 0xBF {
                slice = slice.dropFirst(3)
            }
        }
        return String(decoding: slice, as: UTF8.self)
    }

    private mutating func processLine(_ line: String, into events: inout [SSEEvent]) {
        // Blank line dispatches the buffered SSE event.
        if line.isEmpty {
            flushEvent(into: &events)
            return
        }

        // Lines beginning with ':' are SSE comments (keep-alive / ping).
        if line.hasPrefix(":") {
            return
        }

        let field: String
        let value: String
        if let colonIndex = line.firstIndex(of: ":") {
            field = String(line[..<colonIndex])
            let afterColon = line.index(after: colonIndex)
            if afterColon < line.endIndex, line[afterColon] == " " {
                value = String(line[line.index(after: afterColon)...])
            } else {
                value = String(line[afterColon...])
            }
        } else {
            field = line
            value = ""
        }

        switch field {
        case "event":
            currentEventName = value
        case "data":
            dataLines.append(value)
        case "id":
            if !value.contains("\u{0000}") {
                currentEventID = value
            }
        default:
            break
        }
    }

    private mutating func flushEvent(into events: inout [SSEEvent]) {
        guard !dataLines.isEmpty else {
            currentEventName = nil
            return
        }

        let payload = dataLines.joined(separator: "\n")
        events.append(SSEEvent(event: currentEventName, data: payload, id: currentEventID))

        currentEventName = nil
        dataLines.removeAll(keepingCapacity: true)
    }
}
