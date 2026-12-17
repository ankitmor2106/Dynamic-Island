import SwiftUI

struct SidebarView: View {
    @Bindable var viewModel: ChatViewModel

    @State private var pendingDelete: UUID?
    @State private var searchText = ""
    @State private var renamingConversationID: UUID?
    @State private var hoveredID: UUID?
    @FocusState private var editingTitle: Bool
    @State private var renameDraft = ""

    private var filteredConversations: [Conversation] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return viewModel.conversations }
        return viewModel.conversations.filter { conv in
            conv.title.localizedCaseInsensitiveContains(trimmed)
                || (conv.attachedDocument?.fileName.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Chats").font(.headline)
                Spacer()
                Text("\(viewModel.conversations.count)").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).frame(height: 46)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search chats", text: $searchText).textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(8).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.bottom, 8)
            let results = filteredConversations
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(results) { conversation in
                        let selected = conversation.id == viewModel.selectedConversationID
                        Group {
                            if renamingConversationID == conversation.id {
                                conversationRow(conversation)
                            } else {
                                Button {
                                    viewModel.selectedConversationID = conversation.id
                                    viewModel.shouldFocusComposerTrigger += 1
                                } label: {
                                    conversationRow(conversation).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .onHover { over in
                            if over { hoveredID = conversation.id }
                            else if hoveredID == conversation.id { hoveredID = nil }
                        }
                        .background(selected ? Color.accentColor.opacity(0.13) :
                                        Color.primary.opacity(hoveredID == conversation.id ? 0.055 : 0),
                                    in: RoundedRectangle(cornerRadius: 9))
                        .contextMenu {
                            Button("Rename…") {
                                beginRename(conversation)
                            }
                            Divider()
                            Button("Delete", role: .destructive) {
                                pendingDelete = conversation.id
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if viewModel.conversations.isEmpty {
                    ContentUnavailableView {
                        Label("No chats yet", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("Your chats will appear here.")
                    }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }

            Divider()
            Label("Right-click to rename or delete", systemImage: "cursorarrow")
                .font(.caption).foregroundStyle(.secondary).padding(.vertical, 12)
        }
        .alert("Delete this chat?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { id in
            Button("Delete", role: .destructive) { viewModel.deleteConversation(id: id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This will permanently delete the conversation.") }
    }

    @ViewBuilder
    private func conversationRow(_ conversation: Conversation) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        conversation.attachedDocument != nil
                            ? Color.accentColor.opacity(0.15)
                            : Color.primary.opacity(0.06)
                    )
                Image(systemName: conversation.attachedDocument != nil ? "doc.text.fill" : "bubble.left.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(conversation.attachedDocument != nil ? Color.accentColor : Color.secondary)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 3) {
                if renamingConversationID == conversation.id {
                    TextField("Conversation title", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .focused($editingTitle)
                        .onAppear { editingTitle = true }
                        .onSubmit {
                            commitRename(id: conversation.id)
                        }
                        .onExitCommand {
                            renamingConversationID = nil
                        }
                } else {
                    HStack(spacing: 5) {
                        Text(conversation.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if viewModel.isStreaming(conversationID: conversation.id) {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                }

                HStack(spacing: 5) {
                    Text(subtitle(for: conversation))
                        .font(.system(size: 11))
                        .foregroundStyle(conversation.attachedDocument != nil ? Color.accentColor : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    Text(conversation.updatedAt, format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func subtitle(for conversation: Conversation) -> String {
        if let doc = conversation.attachedDocument {
            return doc.fileName
        }
        let model = conversation.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty { return model }
        if let provider = viewModel.resolvedProvider(for: conversation) {
            return provider.displayName
        }
        return conversation.providerDisplayNameSnapshot ?? "No provider"
    }

    private func beginRename(_ conversation: Conversation) {
        renameDraft = conversation.title
        renamingConversationID = conversation.id
    }

    private func commitRename(id: UUID) {
        viewModel.renameConversation(id: id, to: renameDraft)
        renamingConversationID = nil
    }
}
