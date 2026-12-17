import AppKit
import Carbon
import CoreGraphics
import Foundation
import Observation

/// Pure state machine detecting the `Fn + F6 + 6` chord (simultaneous hold or rapid
/// two-key chord) without double-firing on key repeat or re-triggering within cooldown.
struct FnF66ChordDetector: Sendable {
    static let keyCodeF6 = UInt16(kVK_F6)              // 97
    static let keyCode6 = UInt16(kVK_ANSI_6)           // 22
    static let keyCodeKeypad6 = UInt16(kVK_ANSI_Keypad6) // 88

    enum EventKind: Equatable, Sendable {
        case keyDown(keyCode: UInt16, hasDisallowedModifiers: Bool, isRepeat: Bool)
        case keyUp(keyCode: UInt16)
        case flagsChanged(hasFunction: Bool)
    }

    private var heldKeyCodes: Set<UInt16> = []
    private var lastKeyDown: (keyCode: UInt16, timestamp: Date)?
    private var lastTriggerTime: Date = .distantPast

    private let chordWindow: TimeInterval
    private let triggerCooldown: TimeInterval

    init(chordWindow: TimeInterval = 0.70, triggerCooldown: TimeInterval = 0.40) {
        self.chordWindow = chordWindow
        self.triggerCooldown = triggerCooldown
    }

    static func isSixKey(_ keyCode: UInt16) -> Bool {
        keyCode == keyCode6 || keyCode == keyCodeKeypad6
    }

    /// Returns `true` when `F6` and `6` are pressed together or in rapid sequence.
    mutating func process(_ event: EventKind, now: Date = Date()) -> Bool {
        switch event {
        case .flagsChanged(let hasFunction):
            if !hasFunction {
                heldKeyCodes.removeAll()
            }
            return false

        case .keyUp(let keyCode):
            heldKeyCodes.remove(keyCode)
            return false

        case .keyDown(let keyCode, let hasDisallowedModifiers, let isRepeat):
            let isF6 = (keyCode == Self.keyCodeF6)
            let isSix = Self.isSixKey(keyCode)
            guard isF6 || isSix else {
                lastKeyDown = nil
                return false
            }
            guard !isRepeat else { return false }

            guard !hasDisallowedModifiers else {
                heldKeyCodes.remove(keyCode)
                lastKeyDown = nil
                return false
            }

            let companionHeld: Bool
            let companionRecent: Bool
            if isF6 {
                companionHeld = heldKeyCodes.contains(Self.keyCode6) || heldKeyCodes.contains(Self.keyCodeKeypad6)
                if let lastKeyDown,
                   Self.isSixKey(lastKeyDown.keyCode),
                   now.timeIntervalSince(lastKeyDown.timestamp) <= chordWindow {
                    companionRecent = true
                } else {
                    companionRecent = false
                }
            } else {
                companionHeld = heldKeyCodes.contains(Self.keyCodeF6)
                if let lastKeyDown,
                   lastKeyDown.keyCode == Self.keyCodeF6,
                   now.timeIntervalSince(lastKeyDown.timestamp) <= chordWindow {
                    companionRecent = true
                } else {
                    companionRecent = false
                }
            }

            heldKeyCodes.insert(keyCode)

            if (companionHeld || companionRecent),
               now.timeIntervalSince(lastTriggerTime) >= triggerCooldown {
                lastTriggerTime = now
                lastKeyDown = nil
                heldKeyCodes.removeAll()
                return true
            }

            lastKeyDown = (keyCode: keyCode, timestamp: now)
            return false
        }
    }

    mutating func processF6HotKey(pressed: Bool, now: Date = Date()) -> Bool {
        let event: EventKind = pressed
            ? .keyDown(keyCode: Self.keyCodeF6, hasDisallowedModifiers: false,
                       isRepeat: heldKeyCodes.contains(Self.keyCodeF6))
            : .keyUp(keyCode: Self.keyCodeF6)
        return process(event, now: now)
    }

    mutating func recordExternalTrigger(now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(lastTriggerTime) >= triggerCooldown else {
            return false
        }
        lastTriggerTime = now
        lastKeyDown = nil
        heldKeyCodes.removeAll()
        return true
    }
}

/// Carbon consumes registered keys before NSEvent monitors see them.
/// Feed both sources into one detector even when macOS rejects a bare digit hotkey.
@Observable
@MainActor
final class GlobalShortcutManager {
    var hasGlobalEventMonitorPermission: Bool = CGPreflightListenEventAccess() || AXIsProcessTrusted()
    var isCarbonHotKeyRegistered: Bool = false

    private nonisolated static let hotKeySignature: OSType = 0x5343_4854 // 'SCHT'
    private static let f6HotKeyID: UInt32 = 1
    private static let sixHotKeyID: UInt32 = 2
    private static let keypadSixHotKeyID: UInt32 = 3

    private var detector = FnF66ChordDetector()
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    private var carbonHandlerRef: EventHandlerRef?
    private var f6HotKeyRef: EventHotKeyRef?
    private var sixHotKeyRef: EventHotKeyRef?
    private var keypadSixHotKeyRef: EventHotKeyRef?
    private var chordArmExpiryTask: Task<Void, Never>?

    private var onToggle: (@MainActor () -> Void)?

    func start(onToggle: @escaping @MainActor () -> Void) {
        stop()
        self.onToggle = onToggle
        refreshPermissionStatus()

        installCarbonHotKey()

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            self?.handleNSEvent(event) == true ? nil : event
        }

        installGlobalMonitor()

        if !hasGlobalEventMonitorPermission {
            workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshPermissionStatus()
                }
            }
        }
    }

    func stop() {
        detector = FnF66ChordDetector()
        onToggle = nil
        disarmCarbonSixHotKeys()

        if let f6HotKeyRef {
            UnregisterEventHotKey(f6HotKeyRef)
            self.f6HotKeyRef = nil
        }
        isCarbonHotKeyRegistered = false

        if let carbonHandlerRef {
            RemoveEventHandler(carbonHandlerRef)
            self.carbonHandlerRef = nil
        }

        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }

    func refreshPermissionStatus() {
        let granted = CGPreflightListenEventAccess() || AXIsProcessTrusted()
        hasGlobalEventMonitorPermission = granted
        if granted {
            if globalMonitor == nil {
                installGlobalMonitor()
            }
            if let workspaceObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
                self.workspaceObserver = nil
            }
        }
    }

    func requestGlobalShortcutPermission() {
        let granted = CGRequestListenEventAccess()
        hasGlobalEventMonitorPermission = granted || AXIsProcessTrusted()
        if hasGlobalEventMonitorPermission {
            installGlobalMonitor()
        } else if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(settingsURL)
        }
    }

    // MARK: - Carbon Global HotKey (No TCC Permission Required)

    private func installCarbonHotKey() {
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard paramStatus == noErr, hotKeyID.signature == GlobalShortcutManager.hotKeySignature else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalShortcutManager>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                MainActor.assumeIsolated {
                    manager.handleCarbonHotKey(id: id, pressed: pressed)
                }
                return noErr
            },
            events.count,
            &events,
            selfPointer,
            &carbonHandlerRef
        )

        guard handlerStatus == noErr else {
            isCarbonHotKeyRegistered = false
            return
        }

        let f6ID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.f6HotKeyID)
        let regStatus = RegisterEventHotKey(
            UInt32(kVK_F6),
            0,
            f6ID,
            GetApplicationEventTarget(),
            0,
            &f6HotKeyRef
        )
        isCarbonHotKeyRegistered = (regStatus == noErr)
    }

    private func handleCarbonHotKey(id: UInt32, pressed: Bool) {
        switch id {
        case Self.f6HotKeyID:
            if detector.processF6HotKey(pressed: pressed) {
                disarmCarbonSixHotKeys()
                onToggle?()
            } else if pressed {
                armCarbonSixHotKeys()
                // A simultaneous 6 can already be down before registration completes.
                let source = CGEventSourceStateID.combinedSessionState
                if CGEventSource.keyState(source, key: FnF66ChordDetector.keyCode6)
                    || CGEventSource.keyState(source, key: FnF66ChordDetector.keyCodeKeypad6) {
                    disarmCarbonSixHotKeys()
                    triggerToggle()
                }
            } else if sixHotKeyRef != nil || keypadSixHotKeyRef != nil {
                expireCarbonSixHotKeys()
            }
        case Self.sixHotKeyID, Self.keypadSixHotKeyID:
            guard pressed else { return }
            disarmCarbonSixHotKeys()
            triggerToggle()
        default:
            break
        }
    }

    private func armCarbonSixHotKeys() {
        disarmCarbonSixHotKeys()

        let sixID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.sixHotKeyID)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_6),
            UInt32(kEventKeyModifierFnMask),
            sixID,
            GetApplicationEventTarget(),
            0,
            &sixHotKeyRef
        )

        let keypadSixID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.keypadSixHotKeyID)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_Keypad6),
            UInt32(kEventKeyModifierFnMask),
            keypadSixID,
            GetApplicationEventTarget(),
            0,
            &keypadSixHotKeyRef
        )

        // Bound the registration even if the keyboard disconnects before key-up.
        expireCarbonSixHotKeys(after: .seconds(10))
    }

    private func expireCarbonSixHotKeys(after delay: Duration = .milliseconds(700)) {
        chordArmExpiryTask?.cancel()
        chordArmExpiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.disarmCarbonSixHotKeys()
        }
    }

    private func disarmCarbonSixHotKeys() {
        chordArmExpiryTask?.cancel()
        chordArmExpiryTask = nil

        if let sixHotKeyRef {
            UnregisterEventHotKey(sixHotKeyRef)
            self.sixHotKeyRef = nil
        }
        if let keypadSixHotKeyRef {
            UnregisterEventHotKey(keypadSixHotKeyRef)
            self.keypadSixHotKeyRef = nil
        }
    }

    // MARK: - NSEvent Local + Global Monitor

    private func installGlobalMonitor() {
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            _ = self?.handleNSEvent(event)
        }
    }

    @discardableResult
    private func handleNSEvent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasDisallowed = !modifiers.intersection([.command, .control, .option]).isEmpty

        let mapped: FnF66ChordDetector.EventKind
        switch event.type {
        case .flagsChanged:
            mapped = .flagsChanged(hasFunction: modifiers.contains(.function))
        case .keyUp:
            mapped = .keyUp(keyCode: event.keyCode)
        case .keyDown:
            mapped = .keyDown(
                keyCode: event.keyCode,
                hasDisallowedModifiers: hasDisallowed,
                isRepeat: event.isARepeat
            )
        default:
            return false
        }

        if detector.process(mapped) {
            disarmCarbonSixHotKeys()
            onToggle?()
            return true
        }
        return false
    }

    private func triggerToggle() {
        guard detector.recordExternalTrigger() else { return }
        onToggle?()
    }
}
