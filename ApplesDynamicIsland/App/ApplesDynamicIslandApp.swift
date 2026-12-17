import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let chatViewModel = ChatViewModel()
    let windowManager = AppWindowManager()
    let shortcutManager = GlobalShortcutManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.willSleepNotification] {
            center.addObserver(self, selector: #selector(clearSessionKeys(_:)), name: name, object: nil)
        }
        windowManager.configure(chatViewModel: chatViewModel)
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
