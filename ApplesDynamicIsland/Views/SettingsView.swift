import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: SettingsViewModel

    @Environment(\.colorScheme) private var colorScheme
    @State private var revealAPIKey = false
    @State private var showDeleteConfirmation = false

    private let compatiblePresets: [(name: String, baseURL: String, model: String)] = [
        ("OpenRouter", "https://openrouter.ai/api/v1", "anthropic/claude-sonnet-4"),
        ("Groq", "https://api.groq.com/openai/v1", "llama-3.3-70b-versatile"),
        ("Mistral", "https://api.mistral.ai/v1", "mistral-large-latest"),
        ("DeepSeek", "https://api.deepseek.com/v1", "deepseek-chat"),
        ("Together AI", "https://api.together.xyz/v1", "meta-llama/Llama-3.3-70B-Instruct-Turbo"),
        ("Ollama (Local)", "http://localhost:11434/v1", "llama3.2"),
        ("LM Studio (Local)", "http://localhost:1234/v1", "local-model")
    ]

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width < 580 {
                VStack(spacing: 0) {
                    compactProviderToolbar
                    Divider()
                    providerDetailForm
                }
            } else {
                HSplitView {
                    providerSidebar
                        .frame(minWidth: 205, idealWidth: 235, maxWidth: 270)

                    providerDetailForm
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 360, minHeight: 420)
        .background(Color(nsColor: .windowBackgroundColor))
        .accentColor(MainWindowView.chatAccent)
        .background(WindowAccessor())
        .onAppear {
            viewModel.onAppear()
        }
        .confirmationDialog(
            "Delete Provider?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            if let selectedID = viewModel.selectedProviderID {
                Button("Delete Provider", role: .destructive) {
                    Task {
                        await viewModel.deleteProvider(id: selectedID)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the provider configuration and deletes its API key from the macOS Keychain.")
        }
    }

    private var compactProviderToolbar: some View {
        HStack(spacing: 8) {
            Picker(
                "Provider",
                selection: Binding(
                    get: { viewModel.selectedProviderID },
                    set: { newID in
                        if let newID, let provider = viewModel.providers.first(where: { $0.id == newID }) {
                            viewModel.selectProvider(provider)
                        }
                    }
                )
            ) {
                if viewModel.providers.isEmpty {
                    Text("New Provider").tag(UUID?.none)
                }
                ForEach(viewModel.providers) { provider in
                    Text(provider.displayName).tag(Optional(provider.id))
                }
            }
            .labelsHidden()

            Menu {
                ForEach(ProviderRegistry.allDescriptors) { descriptor in
                    Button(descriptor.displayName) {
                        viewModel.beginNewProvider(kind: descriptor.kind)
                    }
                }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if viewModel.selectedProviderID != nil {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete selected provider")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var providerSidebar: some View {
        VStack(spacing: 0) {
            List(selection: Binding(
                get: { viewModel.selectedProviderID },
                set: { newID in
                    if let newID, let provider = viewModel.providers.first(where: { $0.id == newID }) {
                        viewModel.selectProvider(provider)
                    }
                }
            )) {
                if viewModel.providers.isEmpty {
                    Text("No saved providers yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(viewModel.providers) { provider in
                        HStack(spacing: 9) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.14))
                                Image(systemName: iconName(for: provider.kind))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            .frame(width: 24, height: 24)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.displayName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                                Text(ProviderRegistry.descriptor(for: provider.kind)?.displayName ?? provider.kind.rawValue)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            let hasKey = viewModel.hasKeyInKeychain(for: provider.id)
                            Image(systemName: hasKey ? "key.fill" : "key")
                                .font(.system(size: 11))
                                .foregroundStyle(hasKey ? Color.green : Color.orange)
                                .help(hasKey ? "API key stored in Keychain" : "No API key stored")
                        }
                        .tag(provider.id)
                        .padding(.vertical, 3)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 8) {
                Menu {
                    ForEach(ProviderRegistry.allDescriptors) { descriptor in
                        Button(descriptor.displayName) {
                            viewModel.beginNewProvider(kind: descriptor.kind)
                        }
                    }
                } label: {
                    Label("Add Provider", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.borderlessButton)

                Spacer()

                if viewModel.selectedProviderID != nil {
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Delete selected provider")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private var providerDetailForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.accentColor.opacity(0.20), Color.purple.opacity(0.14)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: iconName(for: viewModel.draftKind))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 38, height: 38)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.isEditingNewProvider ? "Add AI Provider" : (viewModel.draftDisplayName.isEmpty ? "Edit Provider" : viewModel.draftDisplayName))
                            .font(.title3.weight(.semibold))
                        if let subtitle = viewModel.selectedDescriptor?.subtitle {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }

                Form {
                    Section("Provider Configuration") {
                        Picker(
                            "Provider Type",
                            selection: Binding(
                                get: { viewModel.draftKind },
                                set: { viewModel.handleKindChanged(to: $0) }
                            )
                        ) {
                            ForEach(ProviderRegistry.allDescriptors) { descriptor in
                                Text(descriptor.displayName).tag(descriptor.kind)
                            }
                        }

                        TextField("Display Name", text: $viewModel.draftDisplayName)
                            .textFieldStyle(.roundedBorder)

                        if viewModel.selectedDescriptor?.supportsCustomBaseURL == true {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    TextField(
                                        "Base URL",
                                        text: $viewModel.draftBaseURL,
                                        prompt: Text(viewModel.selectedDescriptor?.baseURLPlaceholder ?? "https://api.example.com/v1")
                                    )
                                    .textFieldStyle(.roundedBorder)

                                    Menu("Presets") {
                                        ForEach(compatiblePresets, id: \.name) { preset in
                                            Button(preset.name) {
                                                viewModel.draftDisplayName = preset.name
                                                viewModel.draftBaseURL = preset.baseURL
                                                viewModel.draftDefaultModel = preset.model
                                            }
                                        }
                                    }
                                    .fixedSize()
                                }
                                Text("Covers OpenRouter, Groq, Together, Mistral, DeepSeek, Ollama, LM Studio, and more.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Section("Authentication") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Group {
                                    if revealAPIKey {
                                        TextField(
                                            "API Key",
                                            text: $viewModel.draftAPIKey,
                                            prompt: Text(viewModel.keyPlaceholder)
                                        )
                                    } else {
                                        SecureField(
                                            "API Key",
                                            text: $viewModel.draftAPIKey,
                                            prompt: Text(viewModel.keyPlaceholder)
                                        )
                                    }
                                }
                                .textFieldStyle(.roundedBorder)

                                Button {
                                    revealAPIKey.toggle()
                                } label: {
                                    Image(systemName: revealAPIKey ? "eye.slash" : "eye")
                                }
                                .buttonStyle(.borderless)
                                .help(revealAPIKey ? "Hide API key" : "Reveal API key")
                            }

                            .disabled(viewModel.removeSavedKey)
                            .onChange(of: viewModel.selectedProviderID) { _, _ in revealAPIKey = false }

                            if viewModel.hasSavedKey && viewModel.draftAPIKey.isEmpty {
                                Toggle("Remove saved key when saving", isOn: $viewModel.removeSavedKey)
                            }
                            Label("API keys are saved in macOS Keychain.", systemImage: "lock.shield")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section("Default Model") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Picker(
                                    "Model List",
                                    selection: Binding(
                                        get: {
                                            viewModel.availableModels.contains(viewModel.draftDefaultModel)
                                                ? viewModel.draftDefaultModel
                                                : "__manual__"
                                        },
                                        set: { newValue in
                                            if newValue != "__manual__" {
                                                viewModel.draftDefaultModel = newValue
                                            }
                                        }
                                    )
                                ) {
                                    ForEach(viewModel.availableModels, id: \.self) { model in
                                        Text(model).tag(model)
                                    }
                                    if !viewModel.availableModels.contains(viewModel.draftDefaultModel) {
                                        Text("Custom (typed manually)").tag("__manual__")
                                    }
                                }

                                Button {
                                    Task {
                                        await viewModel.fetchModels()
                                    }
                                } label: {
                                    if viewModel.isFetchingModels {
                                        ProgressView()
                                            .controlSize(.small)
                                    } else {
                                        Label("Refresh", systemImage: "arrow.clockwise")
                                    }
                                }
                                .disabled(viewModel.isFetchingModels)
                                .help("Fetch available models from provider")
                            }

                            TextField(
                                "Default Model (or type manually)",
                                text: $viewModel.draftDefaultModel,
                                prompt: Text(viewModel.selectedDescriptor?.defaultModel ?? "model-id")
                            )
                            .textFieldStyle(.roundedBorder)
                        }
                    }
                }
                .formStyle(.grouped)

                connectionFeedbackView

                WrapFlowLayout(horizontalSpacing: 12, verticalSpacing: 8) {
                    Button {
                        Task {
                            await viewModel.testConnection()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if case .testing = viewModel.connectionTestState {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "network")
                            }
                            Text("Test Connection")
                        }
                    }
                    .disabled({
                        if case .testing = viewModel.connectionTestState { return true }
                        return false
                    }())

                    Button("Save Provider") {
                        Task {
                            await viewModel.saveCurrentProvider()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private var connectionFeedbackView: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch viewModel.connectionTestState {
            case .idle:
                EmptyView()
            case .testing:
                feedbackCard(
                    icon: "hourglass",
                    text: "Testing connection…",
                    tint: .secondary
                )
            case .success(let message):
                feedbackCard(
                    icon: "checkmark.circle.fill",
                    text: message,
                    tint: .green
                )
            case .failure(let message):
                feedbackCard(
                    icon: "xmark.octagon.fill",
                    text: message,
                    tint: .red
                )
            }

            if let errorMessage = viewModel.errorMessage {
                feedbackCard(
                    icon: "exclamationmark.triangle.fill",
                    text: errorMessage,
                    tint: .orange
                )
            }

            if let statusNotice = viewModel.statusNotice {
                feedbackCard(
                    icon: "checkmark.circle",
                    text: statusNotice,
                    tint: .accentColor
                )
            }
        }
    }

    private func feedbackCard(icon: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(colorScheme == .dark ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        )
    }

    private func iconName(for kind: ProviderKind) -> String {
        switch kind {
        case .anthropic:
            return "text.bubble.fill"
        case .openai:
            return "cpu"
        case .gemini:
            return "sparkles"
        default:
            return "server.rack"
        }
    }
}
