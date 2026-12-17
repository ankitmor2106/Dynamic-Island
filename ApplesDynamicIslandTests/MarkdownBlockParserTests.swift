import Foundation
import Testing
@testable import ApplesDynamicIsland

struct MarkdownBlockParserTests {
    @Test func parsesHeadingsListsTablesAndClosedOrStreamingCodeBlocks() {
        let markdown = """
        # Course Notes

        Here is `inline` code and **bold** text.

        - Topic A
        - Topic B

        1. First
        2. Second

        > Note from instructor

        | Exam | Weight |
        | --- | --- |
        | Midterm | 40% |

        ```swift
        let x = 42
        ```

        ```python
        print("streaming"
        """

        let blocks = MarkdownBlockParser.parse(markdown)

        #expect(blocks.contains(.heading(level: 1, text: "Course Notes")))
        #expect(blocks.contains(.unorderedList(["Topic A", "Topic B"])))
        #expect(blocks.contains(.blockquote(["Note from instructor"])))
        #expect(blocks.contains(.table(headers: ["Exam", "Weight"], rows: [["Midterm", "40%"]])))
        #expect(blocks.contains(.codeBlock(language: "swift", code: "let x = 42")))
        #expect(blocks.contains(.codeBlock(language: "python", code: "print(\"streaming\"")))
    }
}
