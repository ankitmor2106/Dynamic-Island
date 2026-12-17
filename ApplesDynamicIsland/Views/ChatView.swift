import SwiftUI

struct ChatView: View {
    @Bindable var viewModel: ChatViewModel
    var isCompact: Bool = false

    @State private var lastScrollTriggerTime: Date = .distantPast

    @State private var followsLatest = true

    var body: some View {
        let chat = viewModel.selectedConversation
        let fresh = chat?.messages.isEmpty ?? true
        return VStack(spacing: 0) {
            if let chat, !fresh {
                messageFeed(for: chat)
            } else {
                Spacer(minLength: 0)
                ViewThatFits(in: .vertical) {
                    welcome.fixedSize(horizontal: false, vertical: true)
                    Color.clear.frame(height: 0)
                }
                .layoutPriority(-1)
            }
            ChatInputView(viewModel: viewModel, isCompact: isCompact)
                .frame(maxWidth: fresh ? 640 : 790)
            if fresh {
                Spacer(minLength: 0)
                HStack(spacing: 18) {
                    hint("↵", "Send")
                    hint("⇧ ↵", "New line")
                    if !isCompact { hint("fn  F6  6", "Show or hide") }
                }
                .padding(.bottom, 18)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if fresh {
                RadialGradient(colors: [Color.indigo.opacity(0.085), .clear],
                               center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: 340)
            }
        }
    }

    private func hint(_ keys: String, _ action: String) -> some View {
        HStack(spacing: 6) {
            Text(keys).font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(.horizontal, 5).frame(height: 19)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15)))
            Text(action).font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
    }

    private func messageFeed(for conversation: Conversation) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                let streaming = viewModel.isStreaming(conversationID: conversation.id)
                LazyVStack(alignment: .leading, spacing: isCompact ? 12 : 16) {
                    ForEach(conversation.messages) { message in
                        let isLast = message.id == conversation.messages.last?.id
                        let isStreamingThis = isLast
                            && message.role == .assistant
                            && streaming

                        let conversationID = conversation.id
                        let messageID = message.id
                        MessageBubbleView(
                            message: message,
                            isStreamingThisMessage: isStreamingThis,
                            canRegenerate: message.role == .assistant && !streaming,
                            isCompact: isCompact,
                            onRegenerate: {
                                viewModel.regenerate(messageID: messageID, in: conversationID)
                            }
                        ).equatable()
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("chat-bottom-anchor")
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, isCompact ? 18 : 34)
                .padding(.vertical, isCompact ? 14 : 18)
                .frame(maxWidth: .infinity)
            }
            .modifier(ReadingPosition(followsLatest: $followsLatest))
            .overlay(alignment: .bottom) {
                if !followsLatest {
                    Button {
                        followsLatest = true
                        scrollToBottom(proxy: proxy, force: true)
                    } label: {
                        Image(systemName: "arrow.down").font(.headline)
                            .frame(width: 34, height: 34)
                            .background(.regularMaterial, in: Circle())
                            .shadow(color: .black.opacity(0.13), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain).padding(10)
                    .accessibilityLabel("Jump to latest message")
                    .help("Jump to latest message")
                }
            }
            .onAppear {
                followsLatest = true
                scrollToBottom(proxy: proxy, force: true)
            }
            .onChange(of: conversation.messages.count) { _, _ in
                followsLatest = true
                scrollToBottom(proxy: proxy, force: true)
            }
            .onChange(of: conversation.messages.last?.content) { _, _ in
                if viewModel.isStreaming(conversationID: conversation.id) {
                    scrollToBottom(proxy: proxy, force: false)
                }
            }
            .onChange(of: viewModel.isStreaming(conversationID: conversation.id)) { _, isNowStreaming in
                if !isNowStreaming {
                    scrollToBottom(proxy: proxy, force: true)
                }
            }
            .onChange(of: conversation.id) { _, _ in
                followsLatest = true
                scrollToBottom(proxy: proxy, force: true)
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, force: Bool) {
        let now = Date()
        if !force && now.timeIntervalSince(lastScrollTriggerTime) < 0.06 {
            return
        }
        lastScrollTriggerTime = now
        Task { @MainActor in
            guard followsLatest else { return }
            proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
        }
    }

    private var welcome: some View {
        VStack(spacing: isCompact ? 10 : 16) {
            RibbonMark()
                .frame(width: isCompact ? 108 : 146, height: isCompact ? 48 : 68)
            Text("How can I help?")
                .font(.system(size: isCompact ? 29 : 37, weight: .medium, design: .serif))
                .tracking(-0.9)
        }
        .padding(.bottom, isCompact ? 12 : 22)
    }
}

private struct ReadingPosition: ViewModifier {
    @Binding var followsLatest: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGPoint.self) { geometry in
                CGPoint(x: geometry.contentOffset.y,
                        y: geometry.contentSize.height - geometry.visibleRect.maxY)
            } action: { old, new in
                if new.y < 30 { followsLatest = true }
                else if new.x < old.x { followsLatest = false }
            }
        } else {
            content
        }
    }
}

/// A set of continuous curves that share the same two endpoints.
struct RibbonMark: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height * 0.82
            context.translateBy(x: 0, y: size.height * 0.12)
            let ink = Gradient(colors: [
                Color(red: 0.15, green: 0.72, blue: 0.92),
                scheme == .dark ? Color(red: 0.55, green: 0.58, blue: 1) : Color(red: 0.24, green: 0.29, blue: 0.93),
                Color(red: 0.71, green: 0.34, blue: 0.93)
            ])
            for line in 0...22 {
                let t = CGFloat(line) / 22
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 0.57 * h))
                path.addCurve(to: CGPoint(x: w * 0.5, y: h * (0.24 + 0.54 * t)),
                              control1: CGPoint(x: w * 0.21, y: h * (0.58 - 1.18 * t)),
                              control2: CGPoint(x: w * 0.28, y: h * (1.64 - 1.57 * t)))
                path.addCurve(to: CGPoint(x: w, y: h * 0.42),
                              control1: CGPoint(x: w * 0.72, y: h * (-0.65 + 1.58 * t)),
                              control2: CGPoint(x: w * 0.79, y: h * (1.78 - 1.38 * t)))
                context.stroke(path, with: .linearGradient(ink, startPoint: .zero, endPoint: CGPoint(x: w, y: 0)),
                               lineWidth: max(0.6, w / 170))
            }
        }
        .accessibilityHidden(true)
    }
}
