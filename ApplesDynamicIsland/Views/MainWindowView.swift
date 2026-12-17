import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @Bindable var viewModel: ChatViewModel

    @Environment(\.openAppSettings) private var openSettings
    @AppStorage("chat.sidebarVisible") private var showSidebar = false
    @Environment(\.colorScheme) private var scheme
    @State private var showHistory = false

    var body: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 680
            let sidebarWidth = min(270, max(220, geometry.size.width * 0.28))
            let split = !narrow && showSidebar
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Button {
                        if narrow { showHistory.toggle() } else { showSidebar.toggle() }
                    } label: {
                        Image(systemName: split ? "sidebar.leading" : "sidebar.left")
                    }
                    .help("Chat history")
                    .accessibilityLabel("Chat history")
                    .popover(isPresented: $showHistory) {
                        SidebarView(viewModel: viewModel)
                            .frame(width: 265, height: 330)
                            .onChange(of: viewModel.selectedConversationID) { _, _ in
                                showHistory = false
                            }
                    }
                    if let title = viewModel.selectedConversation?.title, title != Conversation.defaultTitle {
                        Text(title).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).padding(.leading, 4)
                    }
                    Spacer(minLength: 0)
                    Button { viewModel.startFreshChat() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.pencil")
                            if geometry.size.width > 420 {
                                Text("New chat").font(.system(size: 12, weight: .medium))
                            }
                        }
                    }
                    .help("New chat (⌘N)")
                    .accessibilityLabel("New chat")
                    Button { openSettings() } label: { Image(systemName: "gearshape") }
                        .help("Settings (⌘,)")
                        .accessibilityLabel("Settings")
                }
                .buttonStyle(ChatToolbarStyle())
                .padding(.leading, 84).padding(.trailing, 12)
                .frame(height: 44)
                HStack(spacing: 0) {
                    if split {
                        SidebarView(viewModel: viewModel)
                            .frame(width: sidebarWidth)
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
                    }
                    ChatView(viewModel: viewModel, isCompact: geometry.size.width - (split ? sidebarWidth : 0) < 480)
                }
            }
        }
        .background(scheme == .dark ? Color(red: 0.085, green: 0.088, blue: 0.11)
                                    : Color(red: 0.978, green: 0.98, blue: 0.99))
        .ignoresSafeArea(.container, edges: .top)
        .accentColor(Self.chatAccent)
        .frame(minWidth: 340, minHeight: 420)
        .fileImporter(
            isPresented: $viewModel.showDocumentImporter,
            allowedContentTypes: [.pdf, .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task {
                    await viewModel.attachDocument(from: url)
                }
            case .failure(let error):
                viewModel.activeError = .documentImportFailed(reason: error.localizedDescription)
            }
        }
        .alert(
            "Error",
            isPresented: Binding(
                get: { viewModel.activeError != nil },
                set: { isPresented in
                    if !isPresented {
                        viewModel.activeError = nil
                    }
                }
            ),
            presenting: viewModel.activeError
        ) { error in
            if case .providerNotConfigured = error {
                Button("Open Settings") {
                    viewModel.activeError = nil
                    openSettings()
                }
            } else if case .missingAPIKey = error {
                Button("Open Settings") {
                    viewModel.activeError = nil
                    openSettings()
                }
            }
            Button("OK", role: .cancel) {
                viewModel.activeError = nil
            }
        } message: { error in
            let suggestion = error.recoverySuggestion.map { "\n\n\($0)" } ?? ""
            Text((error.errorDescription ?? "An unknown error occurred.") + suggestion)
        }
    }

    static let chatAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.65, green: 0.68, blue: 1, alpha: 1)
            : NSColor(red: 0.31, green: 0.30, blue: 0.83, alpha: 1)
    })
}

struct ChatToolbarStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToolbarItemView(configuration: configuration)
    }

    private struct ToolbarItemView: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.primary.opacity(hovered ? 1 : 0.72))
                .padding(.horizontal, 8).frame(minWidth: 32, minHeight: 30)
                .background(Color.primary.opacity(configuration.isPressed ? 0.12 : hovered ? 0.065 : 0),
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }
    }
}
