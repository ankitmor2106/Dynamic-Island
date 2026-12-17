import AppKit
import Observation
import SwiftUI

private struct OpenAppSettingsKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Void = {}
}

extension EnvironmentValues {
    var openAppSettings: @MainActor @Sendable () -> Void {
        get { self[OpenAppSettingsKey.self] }
        set { self[OpenAppSettingsKey.self] = newValue }
    }
}

/// Non-activating floating `NSPanel` allowing the chatbot to stay visible over all Spaces
/// and alongside full-screen apps without pulling focus or switching Spaces.
final class FloatingChatPanel: NSPanel {
    var onCommandNewChat: (() -> Void)?
    var onCommandLoadDocument: (() -> Void)?
    var onCommandRegenerate: (() -> Void)?
    var onCommandStop: (() -> Void)?
    var onCommandOpenSettings: (() -> Void)?
    var onCommandClose: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .titled, .resizable, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        configurePanelBehavior()
    }

    func configurePanelBehavior() {
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        sharingType = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        title = "Apple's Dynamic Island"
        titleVisibility = .visible
        minSize = NSSize(width: 340, height: 420)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) {
            return true
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        if modifiers == .command {
            switch chars {
            case "n":
                onCommandNewChat?()
                return true
            case "o":
                onCommandLoadDocument?()
                return true
            case "r":
                onCommandRegenerate?()
                return true
            case ".":
                onCommandStop?()
                return true
            case ",":
                onCommandOpenSettings?()
                return true
            case "m":
                performMiniaturize(nil)
                return true
            case "w":
                onCommandClose?()
                return true
            case "q":
                NSApp.terminate(nil)
                return true
            case "c":
                return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            case "v":
                return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
            case "x":
                return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
            case "a":
                return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
            case "z":
                return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
            default:
                break
            }
        } else if modifiers == [.command, .shift], chars == "z" {
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
        }

        return false
    }
}

/// Manages the floating chat `NSPanel` and floating settings `NSPanel` for an `.accessory` app.
@Observable
@MainActor
final class AppWindowManager: NSObject, NSWindowDelegate {
    var isChatPanelVisible: Bool = false

    private var chatPanel: FloatingChatPanel?
    private var settingsPanel: FloatingChatPanel?
    private weak var chatViewModel: ChatViewModel?
    private var settingsViewModel: SettingsViewModel?

    func configure(chatViewModel: ChatViewModel) {
        guard self.chatViewModel == nil else { return }
        self.chatViewModel = chatViewModel
        self.settingsViewModel = SettingsViewModel(chatViewModel: chatViewModel)
        buildChatPanelIfNeeded()
        showChatPanel()
    }

    func showChatPanel() {
        buildChatPanelIfNeeded()
        guard let chatPanel else { return }
        if chatPanel.isMiniaturized {
            chatPanel.deminiaturize(nil)
        }
        chatPanel.orderFrontRegardless()
        chatPanel.makeKey()
        chatViewModel?.shouldFocusComposerTrigger += 1
        isChatPanelVisible = true
    }

    func hideChatPanel() {
        chatPanel?.orderOut(nil)
        isChatPanelVisible = false
    }

    func minimizeChatPanel() {
        guard let chatPanel, chatPanel.isVisible, !chatPanel.isMiniaturized else { return }
        chatPanel.miniaturize(nil)
        isChatPanelVisible = false
    }

    func toggleChatPanel() {
        if let chatPanel, chatPanel.isVisible, !chatPanel.isMiniaturized {
            hideChatPanel()
        } else {
            showChatPanel()
        }
    }

    func showSettingsPanel() {
        buildSettingsPanelIfNeeded()
        guard let settingsPanel else { return }
        if settingsPanel.isMiniaturized {
            settingsPanel.deminiaturize(nil)
        }
        settingsPanel.orderFrontRegardless()
        settingsPanel.makeKey()
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === chatPanel {
            hideChatPanel()
            return false
        }
        if sender === settingsPanel {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    func windowDidMiniaturize(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === chatPanel {
            isChatPanelVisible = false
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === chatPanel {
            isChatPanelVisible = true
        }
    }

    // MARK: - Private Builders

    private func buildChatPanelIfNeeded() {
        guard chatPanel == nil, let chatViewModel else { return }

        let panel = FloatingChatPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620))
        panel.delegate = self
        panel.styleMask.insert(.fullSizeContentView)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.setFrameAutosaveName("SyllabusChatFloatingPanel")
        if !panel.setFrameUsingName("SyllabusChatFloatingPanel") {
            panel.center()
        }

        panel.onCommandNewChat = { [weak chatViewModel] in
            chatViewModel?.startFreshChat()
        }
        panel.onCommandLoadDocument = { [weak chatViewModel] in
            guard let chatViewModel else { return }
            chatViewModel.showDocumentImporter = true
        }
        panel.onCommandRegenerate = { [weak chatViewModel] in
            chatViewModel?.regenerateLastResponse()
        }
        panel.onCommandStop = { [weak chatViewModel] in
            chatViewModel?.stopStreaming()
        }
        panel.onCommandOpenSettings = { [weak self] in
            self?.showSettingsPanel()
        }
        panel.onCommandClose = { [weak self] in
            self?.hideChatPanel()
        }

        let rootView = MainWindowView(viewModel: chatViewModel)
            .environment(\.openAppSettings, { [weak self] in
                self?.showSettingsPanel()
            })
            .task {
                await chatViewModel.loadInitialData()
            }

        panel.contentViewController = NSHostingController(rootView: rootView)
        chatPanel = panel
    }

    private func buildSettingsPanelIfNeeded() {
        guard settingsPanel == nil, let settingsViewModel else { return }

        let panel = FloatingChatPanel(contentRect: NSRect(x: 0, y: 0, width: 740, height: 520))
        panel.title = "Apple's Dynamic Island Settings"
        panel.minSize = NSSize(width: 360, height: 420)
        panel.delegate = self
        panel.center()
        panel.onCommandClose = { [weak panel] in
            panel?.orderOut(nil)
        }

        let rootView = SettingsView(viewModel: settingsViewModel)
        panel.contentViewController = NSHostingController(rootView: rootView)
        settingsPanel = panel
    }
}
