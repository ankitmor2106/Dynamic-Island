import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import ApplesDynamicIsland

struct DocumentExtractorTests {
    @Test func extractsPlainTextAndBuildsAttachmentPrompt() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let txtURL = tempDir.appendingPathComponent("syllabus.txt")
        try "Final exam is on December 18 at 9:00 AM.\r\nBring a pencil.".write(to: txtURL, atomically: true, encoding: .utf8)

        let extractor = DocumentExtractor()
        let document = try extractor.extractDocument(from: txtURL)

        #expect(document.fileName == "syllabus.txt")
        #expect(document.pageCount == nil)
        #expect(document.extractedText == "Final exam is on December 18 at 9:00 AM.\nBring a pencil.")
        #expect(document.systemPrompt.contains("Answer other questions normally"))
        #expect(document.systemPrompt.contains("Final exam is on December 18 at 9:00 AM."))
    }

    @Test func extractsTextFromMultiPagePDF() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PDFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pdfURL = tempDir.appendingPathComponent("course.pdf")
        try writeSamplePDF(to: pdfURL, pages: ["Week 1: Linear Algebra", "Week 2: Probability"])

        let extractor = DocumentExtractor()
        let document = try extractor.extractDocument(from: pdfURL)

        #expect(document.fileName == "course.pdf")
        #expect(document.pageCount == 2)
        #expect(document.extractedText.contains("Week 1: Linear Algebra"))
        #expect(document.extractedText.contains("Week 2: Probability"))
    }

    @Test func rejectsUnsupportedExtensions() throws {
        let fakeURL = URL(fileURLWithPath: "/tmp/image.png")
        let extractor = DocumentExtractor()
        #expect(throws: AppError.self) {
            _ = try extractor.extractDocument(from: fakeURL)
        }
    }

    private func writeSamplePDF(to url: URL, pages: [String]) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            throw AppError.documentImportFailed(reason: "Could not initialize test PDF context.")
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.black
        ]

        for text in pages {
            context.beginPDFPage(nil)
            let nsGraphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsGraphicsContext
            NSString(string: text).draw(at: NSPoint(x: 72, y: 700), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
    }
}
