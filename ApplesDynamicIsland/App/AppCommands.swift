import SwiftUI

struct AppCommands: Commands {
    @Bindable var chatViewModel: ChatViewModel
    let onOpenSettings: @MainActor () -> Void

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") {
                chatViewModel.startFreshChat()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Attach File…") {
                chatViewModel.showDocumentImporter = true
            }
            .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                onOpenSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandMenu("Conversation") {
            Button("Regenerate Last Response") {
                chatViewModel.regenerateLastResponse()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(chatViewModel.selectedConversation == nil || chatViewModel.isCurrentConversationStreaming)

            Button("Stop Generating") {
                chatViewModel.stopStreaming()
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!chatViewModel.isCurrentConversationStreaming)

            Divider()

            Button("Refresh Models") {
                Task {
                    await chatViewModel.refreshModelsForSelectedConversation()
                }
            }
            .disabled(chatViewModel.selectedConversation == nil || chatViewModel.isLoadingModels)
        }
    }
}
