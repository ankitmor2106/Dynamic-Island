import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let chatViewModel = ChatViewModel()
    let windowManager = AppWindowManager()
    let shortcutManager = GlobalShortcutManager()

    static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
            || event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem)?.booleanValue == true
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled && service.status != .requiresApproval { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else {
                try service.unregister()
            }
        } catch {
            if ProcessInfo.processInfo.arguments.contains("--enable-login-item") {
                print("Registration failed: \(error.localizedDescription)")
                return
            }
            NSApp.presentError(error)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.willSleepNotification] {
            center.addObserver(self, selector: #selector(clearSessionKeys(_:)), name: name, object: nil)
        }
        let arguments = ProcessInfo.processInfo.arguments
        let hidden = Self.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
            || arguments.contains("--start-hidden")
        if arguments.contains("--enable-login-item") {
            setLaunchAtLogin(true)
            print("Login item enabled: \(SMAppService.mainApp.status == .enabled)")
            fflush(stdout)
        }
        windowManager.configure(chatViewModel: chatViewModel, startHidden: hidden)
        shortcutManager.start { [weak self] in
            self?.windowManager.toggleChatPanel()
        }
    }

    @objc private func clearSessionKeys(_ notification: Notification) {
        KeychainService.shared.clear()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        windowManager.refreshChatSizeLimit()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearSessionKeys(notification)
        windowManager.stopNotchClicks()
        shortcutManager.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowManager.showChatPanel()
        return true
    }
}

@main
struct ApplesDynamicIslandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Apple's Dynamic Island", systemImage: "sparkles") {
            Button(appDelegate.windowManager.isChatPanelVisible ? "Hide Chat Window (Fn+F6+6)" : "Show Chat Window (Fn+F6+6)") {
                appDelegate.windowManager.toggleChatPanel()
            }

            if !appDelegate.shortcutManager.hasGlobalEventMonitorPermission {
                Button("Allow Input Monitoring for Fn+F6+6…") {
                    appDelegate.shortcutManager.requestGlobalShortcutPermission()
                }
            }

            Button("Minimize Chat Window") {
                appDelegate.windowManager.minimizeChatPanel()
            }
            .keyboardShortcut("m", modifiers: .command)
            .disabled(!appDelegate.windowManager.isChatPanelVisible)

            Divider()

            Button("New Chat") {
                appDelegate.windowManager.showChatPanel()
                appDelegate.chatViewModel.startFreshChat()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Attach File…") {
                appDelegate.windowManager.showChatPanel()
                appDelegate.chatViewModel.showDocumentImporter = true
            }
            .keyboardShortcut("o", modifiers: .command)

            Divider()

            Toggle("Start Hidden at Login", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { appDelegate.setLaunchAtLogin($0) }
            ))

            Button("Settings…") {
                appDelegate.windowManager.showSettingsPanel()
            }
            .keyboardShortcut(",", modifiers: .command)

            Divider()

            Button("Quit Apple's Dynamic Island") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }

        Settings {
            SettingsSceneRoot(chatViewModel: appDelegate.chatViewModel)
        }
        .commands {
            AppCommands(chatViewModel: appDelegate.chatViewModel, onOpenSettings: {
                appDelegate.windowManager.showSettingsPanel()
            })
        }
    }
}

private struct SettingsSceneRoot: View {
    let chatViewModel: ChatViewModel
    @State private var settingsViewModel: SettingsViewModel?

    var body: some View {
        Group {
            if let settingsViewModel {
                SettingsView(viewModel: settingsViewModel)
            } else {
                ProgressView()
                    .frame(width: 720, height: 490)
                    .background(WindowAccessor())
                    .onAppear {
                        settingsViewModel = SettingsViewModel(chatViewModel: chatViewModel)
                    }
            }
        }
    }
}
