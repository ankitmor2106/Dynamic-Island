import AppKit
import SwiftUI

struct MessageBubbleView: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.isStreamingThisMessage == rhs.isStreamingThisMessage &&
            lhs.canRegenerate == rhs.canRegenerate && lhs.isCompact == rhs.isCompact
    }

    let message: ChatMessage
    let isStreamingThisMessage: Bool
    let canRegenerate: Bool
    var isCompact: Bool = false
    let onRegenerate: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openAppSettings) private var openSettings
    @State private var didCopy = false
    @State private var isHoveringUser = false

    private var isUser: Bool {
        message.role == .user
    }

    var body: some View {
        HStack(alignment: .top, spacing: isCompact ? 6 : 12) {
            if isUser {
                Spacer(minLength: isCompact ? 24 : 72)
                userBubble
            } else {
                assistantBubble
            }
        }
    }

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text(message.content)
                .font(.system(size: 15))
                .lineSpacing(3)
                .textSelection(.enabled)
                .padding(.horizontal, isCompact ? 13 : 15)
                .padding(.vertical, isCompact ? 9 : 10.5)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))

            HStack(spacing: 8) {
                copyButton
            }
            .opacity(isHoveringUser || didCopy ? 1 : 0.45)
            .padding(.trailing, 4)
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHoveringUser = hovering
            }
        }
    }

    private var assistantBubble: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RibbonMark().frame(width: 32, height: 18)
                Text(attributionTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if message.isStopped { Text("Stopped").font(.caption).foregroundStyle(.secondary) }
            }

            if !message.content.isEmpty {
                if isStreamingThisMessage {
                    Text(verbatim: message.content)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                } else {
                    MarkdownContentView(markdown: message.content)
                        .textSelection(.enabled)
                }
            } else if isStreamingThisMessage && message.errorMessage == nil {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Thinking…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else if message.isStopped && message.errorMessage == nil {
                Text("Generation stopped before any output was produced.")
                    .font(.subheadline)
                    .italic()
                    .foregroundStyle(.secondary)
            }

            if let errorMessage = message.errorMessage {
                errorBanner(errorMessage)
            }

            if !isStreamingThisMessage {
                HStack(spacing: 6) {
                    if !message.content.isEmpty { copyButton }
                    if canRegenerate && message.errorMessage == nil {
                        Button(action: onRegenerate) {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(ChatToolbarStyle())
                        .accessibilityLabel("Regenerate reply")
                        .help("Regenerate reply")
                    }
                }
            }
        }
        .font(.system(size: 15))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorBanner(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 13))
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }

            WrapFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                if canRegenerate {
                    Button("Retry") {
                        onRegenerate()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Button("Open Settings") {
                    openSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private var copyButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message.content, forType: .string)
            didCopy = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                didCopy = false
            }
        } label: {
            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                .foregroundStyle(didCopy ? Color.green : Color.secondary)
        }
        .buttonStyle(ChatToolbarStyle())
        .accessibilityLabel(didCopy ? "Copied" : "Copy message")
        .help("Copy message text")
    }

    private var attributionTitle: String {
        switch (message.providerName, message.modelName) {
        case (.some(let p), .some(let m)) where !p.isEmpty && !m.isEmpty:
            return "\(p) • \(m)"
        case (.some(let p), _) where !p.isEmpty:
            return p
        case (_, .some(let m)) where !m.isEmpty:
            return m
        default:
            return "Assistant"
        }
    }

}
