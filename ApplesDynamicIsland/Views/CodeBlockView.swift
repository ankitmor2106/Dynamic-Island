import AppKit
import SwiftUI

struct CodeBlockView: View {
    let language: String
    let code: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var didCopy = false

    private var displayLanguage: String {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "text" : trimmed.lowercased()
    }

    private var lineCount: Int {
        max(1, code.components(separatedBy: .newlines).count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(displayLanguage.uppercased())
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), in: Capsule())

                Text("\(lineCount) \(lineCount == 1 ? "line" : "lines")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

                Spacer()

                Button {
                    copyCode()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(didCopy ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(didCopy ? Color.green : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        (didCopy ? Color.green.opacity(0.14) : Color.primary.opacity(0.05)),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .help("Copy code block")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(headerBackground)

            Divider()
                .opacity(0.55)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(SyntaxHighlighter.highlight(code, language: displayLanguage, colorScheme: colorScheme))
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(codeBackground)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10), lineWidth: 1)
        )
    }

    private var headerBackground: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.05)
            : Color.black.opacity(0.035)
    }

    private var codeBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.12, blue: 0.15)
            : Color(nsColor: .textBackgroundColor)
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

/// Lightweight, regex-free scanner syntax highlighter supporting common languages
/// (Swift, Python, JS/TS, Bash, SQL, JSON, C-family) across light & dark modes.
enum SyntaxHighlighter {
    struct Theme {
        let base: Color
        let keyword: Color
        let string: Color
        let comment: Color
        let number: Color
        let typeOrAttribute: Color

        static func forScheme(_ scheme: ColorScheme) -> Theme {
            if scheme == .dark {
                return Theme(
                    base: Color(red: 0.90, green: 0.92, blue: 0.95),
                    keyword: Color(red: 0.98, green: 0.48, blue: 0.72),
                    string: Color(red: 0.98, green: 0.56, blue: 0.45),
                    comment: Color(red: 0.53, green: 0.58, blue: 0.65),
                    number: Color(red: 0.82, green: 0.75, blue: 0.42),
                    typeOrAttribute: Color(red: 0.46, green: 0.82, blue: 0.96)
                )
            } else {
                return Theme(
                    base: Color(red: 0.13, green: 0.15, blue: 0.18),
                    keyword: Color(red: 0.68, green: 0.11, blue: 0.49),
                    string: Color(red: 0.77, green: 0.18, blue: 0.11),
                    comment: Color(red: 0.40, green: 0.46, blue: 0.52),
                    number: Color(red: 0.12, green: 0.25, blue: 0.74),
                    typeOrAttribute: Color(red: 0.05, green: 0.43, blue: 0.57)
                )
            }
        }
    }

    private static let keywords: Set<String> = [
        // Swift / C-family / JS / TS / Rust / Go
        "func", "struct", "class", "enum", "protocol", "extension", "let", "var", "const",
        "if", "else", "switch", "case", "default", "for", "while", "repeat", "do", "break",
        "continue", "return", "throw", "throws", "try", "catch", "guard", "defer", "import",
        "public", "private", "internal", "fileprivate", "open", "static", "final", "mutating",
        "async", "await", "actor", "some", "any", "where", "in", "is", "as", "self", "Self",
        "super", "init", "deinit", "nil", "null", "undefined", "true", "false", "function",
        "export", "interface", "type", "extends", "implements", "new", "this", "typeof", "void",
        "package", "fn", "pub", "impl", "match", "use", "mod",
        // Python
        "def", "lambda", "with", "yield", "pass", "raise", "except", "finally", "from",
        "global", "nonlocal", "None", "True", "False", "and", "or", "not", "elif",
        // SQL
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE",
        "JOIN", "INNER", "LEFT", "RIGHT", "ON", "GROUP", "BY", "ORDER", "LIMIT", "CREATE",
        "TABLE", "ALTER", "DROP", "AS", "AND", "OR", "NOT", "NULL", "select", "from", "where",
        // Bash
        "fi", "then", "elif", "esac", "echo", "export", "local"
    ]

    static func highlight(_ code: String, language: String, colorScheme: ColorScheme) -> AttributedString {
        let theme = Theme.forScheme(colorScheme)
        var attributed = AttributedString(code)
        attributed.foregroundColor = theme.base

        let chars = Array(code.unicodeScalars)
        let count = chars.count
        var i = 0

        let usesHashComments = ["python", "py", "bash", "sh", "zsh", "shell", "yaml", "yml", "ruby", "rb", "toml"].contains(language)
        let usesDashComments = ["sql", "lua", "haskell"].contains(language)
        let isJSON = (language == "json")

        while i < count {
            let ch = chars[i]

            // Line comments: //, #, or --
            if (ch == "/" && i + 1 < count && chars[i + 1] == "/")
                || (usesHashComments && ch == "#")
                || (usesDashComments && ch == "-" && i + 1 < count && chars[i + 1] == "-") {
                let start = i
                while i < count && chars[i] != "\n" {
                    i += 1
                }
                applyColor(theme.comment, scalarRange: start..<i, in: code, to: &attributed)
                continue
            }

            // Block comments: /* ... */
            if ch == "/" && i + 1 < count && chars[i + 1] == "*" {
                let start = i
                i += 2
                while i + 1 < count && !(chars[i] == "*" && chars[i + 1] == "/") {
                    i += 1
                }
                i = min(count, i + 2)
                applyColor(theme.comment, scalarRange: start..<i, in: code, to: &attributed)
                continue
            }

            // Strings: "..." or '...' or `...`
            if ch == "\"" || ch == "'" || (ch == "`" && !isJSON) {
                let quote = ch
                let start = i
                i += 1
                while i < count {
                    if chars[i] == "\\" && i + 1 < count {
                        i += 2
                        continue
                    }
                    if chars[i] == quote {
                        i += 1
                        break
                    }
                    if chars[i] == "\n" {
                        break
                    }
                    i += 1
                }
                if isJSON {
                    var lookahead = i
                    while lookahead < count && (chars[lookahead] == " " || chars[lookahead] == "\t") {
                        lookahead += 1
                    }
                    let color = (lookahead < count && chars[lookahead] == ":") ? theme.typeOrAttribute : theme.string
                    applyColor(color, scalarRange: start..<i, in: code, to: &attributed)
                } else {
                    applyColor(theme.string, scalarRange: start..<i, in: code, to: &attributed)
                }
                continue
            }

            // Attributes / preprocessor directives: @MainActor, #if
            if (ch == "@" || ch == "#") && i + 1 < count && isIdentifierStart(chars[i + 1]) {
                let start = i
                i += 1
                while i < count && isIdentifierContinue(chars[i]) {
                    i += 1
                }
                applyColor(theme.typeOrAttribute, scalarRange: start..<i, in: code, to: &attributed)
                continue
            }

            // Numbers
            if CharacterSet.decimalDigits.contains(ch),
               i == 0 || !isIdentifierContinue(chars[i - 1]) {
                let start = i
                i += 1
                while i < count && (isIdentifierContinue(chars[i]) || chars[i] == ".") {
                    i += 1
                }
                applyColor(theme.number, scalarRange: start..<i, in: code, to: &attributed)
                continue
            }

            // Identifiers & Keywords
            if isIdentifierStart(ch) {
                let start = i
                i += 1
                while i < count && isIdentifierContinue(chars[i]) {
                    i += 1
                }
                let word = String(String.UnicodeScalarView(chars[start..<i]))
                if keywords.contains(word) {
                    applyColor(theme.keyword, scalarRange: start..<i, in: code, to: &attributed)
                } else if let first = word.unicodeScalars.first,
                          CharacterSet.uppercaseLetters.contains(first),
                          word.count > 1 {
                    applyColor(theme.typeOrAttribute, scalarRange: start..<i, in: code, to: &attributed)
                }
                continue
            }

            i += 1
        }

        return attributed
    }

    private static func isIdentifierStart(_ scalar: UnicodeScalar) -> Bool {
        CharacterSet.letters.contains(scalar) || scalar == "_"
    }

    private static func isIdentifierContinue(_ scalar: UnicodeScalar) -> Bool {
        CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
    }

    private static func applyColor(
        _ color: Color,
        scalarRange: Range<Int>,
        in source: String,
        to attributed: inout AttributedString
    ) {
        let scalars = source.unicodeScalars
        let startScalarIdx = scalars.index(scalars.startIndex, offsetBy: scalarRange.lowerBound)
        let endScalarIdx = scalars.index(scalars.startIndex, offsetBy: scalarRange.upperBound)
        guard let attrStart = AttributedString.Index(startScalarIdx, within: attributed),
              let attrEnd = AttributedString.Index(endScalarIdx, within: attributed),
              attrStart < attrEnd
        else { return }
        attributed[attrStart..<attrEnd].foregroundColor = color
    }
}
