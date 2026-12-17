import Foundation
import PDFKit

protocol DocumentExtracting: Sendable {
    func extractDocument(from url: URL) throws -> CourseDocument
}

/// Extracts plain text from user-selected PDF (via PDFKit) or TXT/Markdown files
/// while respecting App Sandbox security-scoped URLs.
struct DocumentExtractor: DocumentExtracting {
    static let supportedExtensions: Set<String> = ["pdf", "txt", "text", "md", "markdown"]

    func extractDocument(from url: URL) throws -> CourseDocument {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let ext = url.pathExtension.lowercased()
        let fileName = url.lastPathComponent

        guard Self.supportedExtensions.contains(ext) else {
            throw AppError.documentImportFailed(reason: "Unsupported file type \".\(ext)\". Select a PDF or TXT file.")
        }

        if ext == "pdf" {
            return try extractPDF(from: url, fileName: fileName)
        } else {
            return try extractTextFile(from: url, fileName: fileName, ext: ext)
        }
    }

    private func extractPDF(from url: URL, fileName: String) throws -> CourseDocument {
        guard let pdf = PDFDocument(url: url) else {
            throw AppError.documentImportFailed(reason: "Unable to open \"\(fileName)\" as a PDF document.")
        }

        if pdf.isLocked {
            throw AppError.documentImportFailed(reason: "\"\(fileName)\" is password-protected. Unlock the PDF before importing.")
        }

        let pageCount = pdf.pageCount
        guard pageCount > 0 else {
            throw AppError.documentImportFailed(reason: "\"\(fileName)\" contains no pages.")
        }

        var pagesText: [String] = []
        pagesText.reserveCapacity(pageCount)

        for index in 0..<pageCount {
            if let page = pdf.page(at: index), let raw = page.string {
                let normalized = normalizeText(raw)
                if !normalized.isEmpty {
                    pagesText.append(normalized)
                }
            }
        }

        let combined = pagesText.joined(separator: "\n\n")
        guard !combined.isEmpty else {
            throw AppError.documentImportFailed(
                reason: "No selectable text was found in \"\(fileName)\". Scanned image-only PDFs require OCR first."
            )
        }

        return CourseDocument(
            fileName: fileName,
            fileExtension: "pdf",
            extractedText: combined,
            pageCount: pageCount
        )
    }

    private func extractTextFile(from url: URL, fileName: String, ext: String) throws -> CourseDocument {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw AppError.documentImportFailed(reason: "Could not read \"\(fileName)\": \(error.localizedDescription)")
        }

        let encodings: [String.Encoding] = [.utf8, .utf16, .isoLatin1, .macOSRoman]
        var decoded: String?
        for encoding in encodings {
            if let string = String(data: data, encoding: encoding) {
                decoded = string
                break
            }
        }

        guard let text = decoded else {
            throw AppError.documentImportFailed(reason: "\"\(fileName)\" is not in a supported text encoding.")
        }

        let normalized = normalizeText(text)
        guard !normalized.isEmpty else {
            throw AppError.documentImportFailed(reason: "\"\(fileName)\" appears to be empty.")
        }

        return CourseDocument(
            fileName: fileName,
            fileExtension: ext,
            extractedText: normalized,
            pageCount: nil
        )
    }

    private func normalizeText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\u{0000}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
