import Foundation
import Testing
@testable import ApplesDynamicIsland

struct SSEStreamParserTests {
    @Test func parsesEventsWithBlankLineBoundaries() {
        var parser = SSEStreamParser()
        let payload = "event: content_block_delta\ndata: {\"text\":\"Hello\"}\n\ndata: [DONE]\n\n"
        let events = parser.feed(Array(payload.utf8)) + parser.finish()

        #expect(events.count == 2)
        #expect(events[0] == SSEEvent(event: "content_block_delta", data: "{\"text\":\"Hello\"}", id: nil))
        #expect(events[1] == SSEEvent(event: nil, data: "[DONE]", id: nil))
    }

    @Test func joinsMultilineDataAndIgnoresComments() {
        var parser = SSEStreamParser()
        let payload = ": keepalive\r\nid: 42\r\ndata: line one\r\ndata: line two\r\n\r\n"
        let events = parser.feed(Array(payload.utf8)) + parser.finish()

        #expect(events.count == 1)
        #expect(events[0].id == "42")
        #expect(events[0].data == "line one\nline two")
    }

    @Test func preservesMultibyteUTF8AcrossSingleByteChunksAndStripsBOM() {
        var parser = SSEStreamParser()
        let rawBytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("data: Hi 🎓 日本語\n\n".utf8)
        var collected: [SSEEvent] = []
        for byte in rawBytes {
            collected.append(contentsOf: parser.feed(byte))
        }
        collected.append(contentsOf: parser.finish())

        #expect(collected.count == 1)
        #expect(collected[0].data == "Hi 🎓 日本語")
    }
}
