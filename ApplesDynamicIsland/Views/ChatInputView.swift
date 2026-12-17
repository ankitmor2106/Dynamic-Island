import AppKit
import SwiftUI

struct ChatInputView: View {
    @Bindable var viewModel: ChatViewModel
    var isCompact: Bool = false
    private var conversation: Conversation? { viewModel.selectedConversation }
    private var isStreaming: Bool { viewModel.isCurrentConversationStreaming }
    private var canSend: Bool {
        !viewModel.providers.isEmpty && !viewModel.isImportingDocument &&
            viewModel.composerText.contains { !$0.isWhitespace }
    }
    private var placeholder: String {
        "Ask anything…"
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openAppSettings) private var openSettings
    @State private var editorHeight: CGFloat = 34
    @State private var isFocused: Bool = false
    @State private var showCustomModelPopover = false
    @State private var customModelDraft = ""

    private var activeProvider: ProviderConfig? {
        viewModel.resolvedProvider(for: conversation)
    }

    private var activeModel: String {
        viewModel.activeModel(for: conversation)
    }

    private var modelOptions: [String] {
        viewModel.availableModels(for: activeProvider)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc = conversation?.attachedDocument {
                attachedDocumentChip(doc, conversationID: conversation?.id)
            }
            ComposerTextView(
                text: $viewModel.composerText,
                placeholder: placeholder,
                measuredHeight: $editorHeight,
                isFocused: $isFocused,
                focusTrigger: viewModel.shouldFocusComposerTrigger,
                onSubmit: {
                    if !isStreaming && canSend { viewModel.sendCurrentMessage() }
                    else if viewModel.providers.isEmpty { openSettings() }
                }
            )
            .frame(height: editorHeight)
            .padding(.horizontal, 5)

            HStack(spacing: 8) {
                attachButton
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 16)
                modelSelectorPill
                Spacer(minLength: 0)
                sendOrStopButton
            }
        }
        .padding(isCompact ? 11 : 14)
        .background {
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.15) : Color.white)
                .shadow(color: Color.indigo.opacity(isFocused ? 0.12 : 0.055), radius: 20, y: 7)
                .shadow(color: .black.opacity(0.055), radius: 3, y: 2)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .strokeBorder(isFocused ? Color.accentColor.opacity(0.44) : Color.primary.opacity(0.12), lineWidth: 1)
        }
        .padding(.horizontal, isCompact ? 14 : 26)
        .padding(.top, 6)
        .padding(.bottom, isCompact ? 14 : 22)
    }

    private var attachButton: some View {
        Button(action: { viewModel.showDocumentImporter = true }) {
            if viewModel.isImportingDocument {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "paperclip")
            }
        }
        .buttonStyle(ChatToolbarStyle())
        .accessibilityLabel("Attach file")
        .disabled(viewModel.isImportingDocument)
        .help("Attach a PDF or text file (⌘O)")
    }

    @ViewBuilder
    private var modelSelectorPill: some View {
        if viewModel.providers.isEmpty {
            Button("Connect provider") { openSettings() }
                .font(.system(size: 12, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .help("Set up an AI provider (⌘,)")
        } else {
            Menu {
                if let activeProvider {
                    Section(activeProvider.displayName) {
                        if modelOptions.isEmpty {
                            Text("No models listed")
                        } else {
                            ForEach(modelOptions, id: \.self) { model in
                                Button {
                                    viewModel.selectModel(model, for: conversation?.id)
                                } label: {
                                    HStack {
                                        Text(model)
                                        if model == activeModel {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                let otherProviders = viewModel.providers.filter { $0.id != activeProvider?.id }
                if !otherProviders.isEmpty {
                    Section("Switch Provider") {
                        ForEach(otherProviders) { provider in
                            Menu(provider.displayName) {
                                let models = viewModel.availableModels(for: provider)
                                if models.isEmpty {
                                    Button("Use \(provider.displayName)") {
                                        viewModel.selectProvider(provider, for: conversation?.id)
                                    }
                                } else {
                                    ForEach(models, id: \.self) { model in
                                        Button(model) {
                                            viewModel.selectProvider(provider, model: model, for: conversation?.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Divider()

                Button("Enter Model Name Manually…") {
                    customModelDraft = activeModel
                    showCustomModelPopover = true
                }

                Button("Refresh Models") {
                    Task {
                        await viewModel.refreshModelsForSelectedConversation()
                    }
                }
                .disabled(activeProvider == nil || viewModel.isLoadingModels)

                Button("Manage Providers in Settings…") {
                    openSettings()
                }
            } label: {
                HStack(spacing: 5) {
                    Text(modelLabelText)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if viewModel.isLoadingModels {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(maxWidth: isCompact ? 160 : 300, alignment: .leading)
            .help(activeProvider.map { "\($0.displayName) • \(activeModel)" } ?? "Select model")
            .popover(isPresented: $showCustomModelPopover, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Custom Model ID")
                        .font(.headline)
                    TextField("e.g. gemini-3.1-flash-lite-preview, gpt-4o", text: $customModelDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                        .onSubmit {
                            applyCustomModel()
                        }
                    HStack {
                        Spacer()
                        Button("Cancel") {
                            showCustomModelPopover = false
                        }
                        Button("Apply") {
                            applyCustomModel()
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(14)
            }
        }
    }

    @ViewBuilder
    private var sendOrStopButton: some View {
        if isStreaming {
            Button { viewModel.stopStreaming() } label: {
                Image(systemName: "stop.fill").font(.system(size: 13))
                    .foregroundStyle(.background).frame(width: 35, height: 35)
                    .background(Color.primary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop generating")
            .help("Stop generating (⌘.)")
        } else {
            Button {
                if viewModel.providers.isEmpty { openSettings() }
                else { viewModel.sendCurrentMessage() }
            } label: {
                Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 35, height: 35)
                    .background(Color(red: 0.32, green: 0.30, blue: 0.86)
                        .opacity(canSend || viewModel.providers.isEmpty ? 1 : 0.48), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend && !viewModel.providers.isEmpty)
            .accessibilityLabel(viewModel.providers.isEmpty ? "Connect provider" : "Send")
            .help(viewModel.providers.isEmpty ? "Connect provider" : "Send message (Enter)")
        }
    }

    private func attachedDocumentChip(_ doc: CourseDocument, conversationID: UUID?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.accentColor)

            Text(doc.fileName)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)

            if !isCompact {
                Text("(\(doc.formattedMetadata))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let conversationID {
                Button {
                    viewModel.removeDocument(from: conversationID)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove attached document")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.accentColor.opacity(0.26), lineWidth: 1)
        )
    }

    private var modelLabelText: String {
        let model = activeModel.isEmpty ? "Select Model" : activeModel
        if !isCompact && viewModel.providers.count > 1, let activeProvider {
            return "\(activeProvider.displayName) · \(model)"
        }
        return model
    }

    private func applyCustomModel() {
        let trimmed = customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.selectModel(trimmed, for: conversation?.id)
        showCustomModelPopover = false
    }
}

/// AppKit-backed NSTextView providing native Enter-to-send, Shift+Enter-for-newline,
/// IME composition safety, placeholder rendering, focus tracking, and dynamic height sizing.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    @Binding var measuredHeight: CGFloat
    @Binding var isFocused: Bool
    let focusTrigger: Int
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = SubmitAwareTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 16)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 0, height: 6)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 2
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.placeholderString = placeholder

        textView.onSubmit = {
            context.coordinator.parent.onSubmit()
        }
        textView.onFocusChanged = { focused in
            Task { @MainActor in
                context.coordinator.parent.isFocused = focused
            }
        }

        textView.onWidthChanged = { [weak coordinator = context.coordinator] in
            coordinator?.recalculateHeight()
        }
        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.recalculateHeight()

        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }

        if textView.string != text {
            textView.string = text
            textView.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            context.coordinator.recalculateHeight()
            textView.needsDisplay = true
        }

        if textView.placeholderString != placeholder {
            textView.placeholderString = placeholder
            textView.needsDisplay = true
        }

        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            Task { @MainActor in
                textView.window?.makeFirstResponder(textView)
            }
        }

    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var textView: SubmitAwareTextView?
        var lastFocusTrigger: Int = 0

        init(_ parent: ComposerTextView) {
            self.parent = parent
            self.lastFocusTrigger = parent.focusTrigger &- 1
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            textView.needsDisplay = true
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer
            else { return }

            layoutManager.ensureLayout(for: textContainer)
            let contentHeight = layoutManager.usedRect(for: textContainer).height + 14
            let clamped = min(max(contentHeight, 32), 140)
            if abs(parent.measuredHeight - clamped) > 0.5 {
                Task { @MainActor [weak self] in
                    self?.parent.measuredHeight = clamped
                }
            }
        }
    }
}

final class SubmitAwareTextView: NSTextView {
    var onWidthChanged: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        if oldWidth != newSize.width { onWidthChanged?() }
    }

    var onSubmit: (() -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    var placeholderString: String = ""

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChanged?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocusChanged?(false) }
        return resigned
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 16),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 0
            let rect = NSRect(
                x: inset.width + padding,
                y: inset.height,
                width: max(0, bounds.width - (inset.width + padding) * 2),
                height: bounds.height - inset.height * 2
            )
            NSString(string: placeholderString).draw(in: rect, withAttributes: attrs)
        }
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn && !hasMarkedText() {
            let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
            if modifiers.isEmpty {
                onSubmit?()
                return
            }
            if modifiers == .shift {
                insertNewline(nil)
                return
            }
        }
        super.keyDown(with: event)
    }
}
