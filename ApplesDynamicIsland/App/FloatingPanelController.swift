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

/// AppKit keeps the window below the menu bar, so hit-test the pointer
/// against the gap in the display's safe areas, in global screen coordinates.
struct NotchTarget {
    let bounds: CGRect
    let clickZone: CGRect

    init?(left: CGRect?, right: CGRect?) {
        guard let left, let right, right.minX > left.maxX,
              min(left.maxY, right.maxY) > max(left.minY, right.minY) else { return nil }
        let bottom = max(left.minY, right.minY)
        // Keep the opening gesture below the camera and out of the menu bar.
        clickZone = CGRect(x: left.maxX, y: bottom - 44, width: right.minX - left.maxX, height: 44)
        bounds = CGRect(x: left.maxX, y: bottom - 12,
                        width: right.minX - left.maxX,
                        height: min(left.maxY, right.maxY) - bottom + 12)
    }

    func contains(_ point: CGPoint) -> Bool {
        bounds.minX...bounds.maxX ~= point.x && bounds.minY...bounds.maxY ~= point.y
    }
}

struct NotchClicks {
    private var down: CGPoint?
    private var first: CGPoint?
    private var lastTime: TimeInterval = 0
    private var count = 0

    mutating func handle(down isDown: Bool, point: CGPoint, time: TimeInterval,
                         interval: TimeInterval, zones: [CGRect]) -> Bool {
        guard zones.contains(where: { $0.contains(point) }) else {
            self = Self()
            return false
        }
        if isDown {
            down = point
            return false
        }
        guard let origin = down, hypot(origin.x - point.x, origin.y - point.y) <= 6 else {
            self = Self()
            return false
        }
        down = nil
        if let first, time - lastTime <= interval, hypot(first.x - point.x, first.y - point.y) <= 12 {
            count += 1
        } else {
            first = point
            count = 1
        }
        lastTime = time
        guard count == 3 else { return false }
        self = Self()
        return true
    }
}

/// Let the empty space in the toolbar initiate the same native drag as the title bar.
struct ChatDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) {}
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
    var isChatPanelVisible: Bool = false {
        didSet {
            guard oldValue != isChatPanelVisible else { return }
            if isChatPanelVisible { stopNotchClicks() } else { startNotchClicks() }
        }
    }

    @ObservationIgnored private var clickMonitors: [Any] = []
    @ObservationIgnored private var clicks = NotchClicks()

    private func startNotchClicks() {
        let types: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: types, handler: { [weak self] event in
            self?.handleNotchClick(event)
        }) { clickMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: types, handler: { [weak self] event in
            self?.handleNotchClick(event)
            return event
        }) { clickMonitors.append(local) }
    }

    func stopNotchClicks() {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors.removeAll()
        clicks = NotchClicks()
    }

    private func handleNotchClick(_ event: NSEvent) {
        guard !isChatPanelVisible else { return }
        let zones = NSScreen.screens.compactMap {
            NotchTarget(left: $0.auxiliaryTopLeftArea, right: $0.auxiliaryTopRightArea)?.clickZone
        }
        if clicks.handle(down: event.type == .leftMouseDown, point: NSEvent.mouseLocation,
                         time: event.timestamp, interval: NSEvent.doubleClickInterval, zones: zones) {
            showChatPanel()
        }
    }

    @ObservationIgnored private var dragTimer: Timer?
    nonisolated static let openingSize = NSSize(width: 400, height: 360)
    @ObservationIgnored private var frameBeforeNotchDrop: NSRect?
    private var chatPanel: FloatingChatPanel?
    private var settingsPanel: FloatingChatPanel?
    private weak var chatViewModel: ChatViewModel?
    private var settingsViewModel: SettingsViewModel?

    func configure(chatViewModel: ChatViewModel, startHidden: Bool = false) {
        guard self.chatViewModel == nil else { return }
        self.chatViewModel = chatViewModel
        self.settingsViewModel = SettingsViewModel(chatViewModel: chatViewModel)
        Task { await chatViewModel.loadInitialData() }
        if startHidden {
            // No panel exists yet, so the visibility observer has not run.
            startNotchClicks()
        } else {
            showChatPanel()
        }
    }

    func showChatPanel() {
        buildChatPanelIfNeeded()
        guard let chatPanel else { return }
        if chatPanel.isMiniaturized {
            chatPanel.deminiaturize(nil)
        }
        restoreCompactFrame(chatPanel)
        chatPanel.orderFrontRegardless()
        chatPanel.makeKey()
        chatViewModel?.shouldFocusComposerTrigger += 1
        isChatPanelVisible = true
    }

    static func chatSizeLimit(for display: NSSize) -> NSSize {
        NSSize(width: floor(display.width * 0.44), height: floor(display.height * 0.44))
    }

    private func applySizeLimits(to panel: FloatingChatPanel, on screen: NSScreen) {
        let limit = Self.chatSizeLimit(for: screen.frame.size)
        panel.minSize = NSSize(width: min(340, limit.width), height: min(320, limit.height))
        panel.maxSize = limit
    }

    func refreshChatSizeLimit() {
        guard let panel = chatPanel, let screen = panel.screen ?? NSScreen.main else { return }
        applySizeLimits(to: panel, on: screen)
        clampChatSize(panel)
    }

    // System tiling and programmatic frame changes can bypass NSWindow.maxSize.
    private func clampChatSize(_ panel: FloatingChatPanel) {
        var frame = panel.frame
        let limit = panel.maxSize
        guard frame.width > limit.width || frame.height > limit.height else { return }
        let top = frame.maxY
        frame.size = NSSize(width: min(frame.width, limit.width), height: min(frame.height, limit.height))
        frame.origin.y = top - frame.height
        panel.setFrame(frame, display: true)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        guard let panel = notification.object as? FloatingChatPanel, panel === chatPanel else { return }
        refreshChatSizeLimit()
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel = notification.object as? FloatingChatPanel, panel === chatPanel else { return }
        clampChatSize(panel)
    }

    // Keep the prior location, but never reuse a resized or tiled window's dimensions.
    static func compactFrame(around frame: NSRect, within screen: NSRect, limit: NSSize = openingSize) -> NSRect {
        let size = NSSize(width: min(openingSize.width, limit.width),
                          height: min(openingSize.height, limit.height))
        let x = (frame.midX - size.width / 2).rounded()
        let y = (frame.midY - size.height / 2).rounded()
        return NSRect(x: max(screen.minX, min(x, screen.maxX - size.width)),
                      y: max(screen.minY, min(y, screen.maxY - size.height)),
                      width: size.width, height: size.height)
    }

    private func restoreCompactFrame(_ panel: FloatingChatPanel) {
        // WindowServer may tile a top-edge drop after the panel has hidden.
        let previous = frameBeforeNotchDrop ?? panel.frame
        frameBeforeNotchDrop = nil
        let center = NSPoint(x: previous.midX, y: previous.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? panel.screen ?? NSScreen.main
        if let screen {
            applySizeLimits(to: panel, on: screen)
            let frame = Self.compactFrame(around: previous, within: screen.visibleFrame, limit: panel.maxSize)
            panel.setFrame(frame, display: false)
        } else {
            panel.setContentSize(Self.openingSize)
        }
    }

    func hideChatPanel() {
        endDragTracking()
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

    func windowWillMove(_ notification: Notification) {
        guard let panel = notification.object as? FloatingChatPanel, panel === chatPanel,
              dragTimer == nil, !panel.inLiveResize, NSEvent.pressedMouseButtons & 1 != 0
        else { return }
        let targets = NSScreen.screens.compactMap {
            NotchTarget(left: $0.auxiliaryTopLeftArea, right: $0.auxiliaryTopRightArea)
        }
        guard !targets.isEmpty else { return }
        let startFrame = panel.frame

        // Native window drags can consume mouse-up inside AppKit's tracking loop.
        // Sample only for this drag, without installing a global event monitor.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak panel] timer in
            MainActor.assumeIsolated {
                guard let self, let panel, panel.isVisible, !panel.isMiniaturized else {
                    timer.invalidate()
                    self?.endDragTracking()
                    return
                }
                let pointer = NSEvent.mouseLocation
                let overNotch = targets.contains { $0.contains(pointer) }
                if NSEvent.pressedMouseButtons & 1 != 0 {
                    let opacity: CGFloat = overNotch ? 0.65 : 1
                    if panel.alphaValue != opacity { panel.alphaValue = opacity }
                    return
                }
                self.endDragTracking()
                if overNotch {
                    self.frameBeforeNotchDrop = startFrame
                    self.hideChatPanel()
                }
            }
        }
        dragTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func endDragTracking() {
        dragTimer?.invalidate()
        dragTimer = nil
        chatPanel?.alphaValue = 1
    }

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
        if let window = notification.object as? FloatingChatPanel, window === chatPanel {
            restoreCompactFrame(window)
            isChatPanelVisible = true
        }
    }

    // MARK: - Private Builders

    private func buildChatPanelIfNeeded() {
        guard chatPanel == nil, let chatViewModel else { return }

        let panel = FloatingChatPanel(contentRect: NSRect(origin: .zero, size: Self.openingSize))
        panel.delegate = self
        panel.styleMask.insert(.fullSizeContentView)
        panel.isRestorable = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        // AppKit frame autosave also restores zoom and tiling after the first orderFront.
        // Start centered and keep the user's position for subsequent shows in this session.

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

        // Keep SwiftUI's layout passes from replacing the panel's min/max frame sizes.
        let container = NSView(frame: NSRect(origin: .zero, size: Self.openingSize))
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        panel.setFrame(container.bounds, display: false)
        panel.center()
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
