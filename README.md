# Apple's Dynamic Island

A native macOS (14+) SwiftUI chatbot supporting multiple AI providers, macOS Keychain API key storage, SSE token streaming, markdown & syntax-highlighted code blocks, local conversation persistence, and optional PDF/TXT attachments.

## Requirements

- macOS 14.0 (Sonoma) or later
- Xcode 15.3+ (Swift 5.9+) — or Swift 5.9+ Command Line Tools for CLI builds and tests

## Setup & Building

### Option 1: Open in Xcode (Recommended for running the sandboxed `.app`)

1. Open `ApplesDynamicIsland.xcodeproj` in Xcode.
2. Select the **Apple's Dynamic Island** scheme and **My Mac** destination.
3. *(Optional)* Under **Signing & Capabilities**, choose your personal or team signing certificate (or leave **Sign to Run Locally** / Automatic signing for local builds).
   - App Sandbox is enabled in `ApplesDynamicIsland/Resources/ApplesDynamicIsland.entitlements` with:
     - **Outgoing Connections (Client)** (`com.apple.security.network.client`)
     - **User Selected File (Read)** (`com.apple.security.files.user-selected.read-only`)
4. Press **⌘R** to build and run, or **⌘U** to run unit tests.

### Option 2: Build & Test via Swift Package Manager

```bash
swift build
swift test
```

---

## Adding API Keys for Each Provider

Open **Settings** with **⌘,** (or **Apple's Dynamic Island → Settings…**), click **+ Add Provider**, fill in your key, click **Test Connection**, and click **Save Provider**. All API keys are stored exclusively in the **macOS Keychain** (`KeychainService`) and never written to `UserDefaults` or JSON files.

### 1. Anthropic (Claude)
- **Provider Type:** `Anthropic (Claude)`
- **API Key:** Create a key in the Anthropic Console (starts with `sk-ant-...`).
- **Model:** Click **Refresh** or **Test Connection** to populate models from `/v1/models`, or enter a model ID manually (e.g. `claude-sonnet-4-6`).

### 2. OpenAI (ChatGPT)
- **Provider Type:** `OpenAI (ChatGPT)`
- **API Key:** Create a key in the OpenAI dashboard (starts with `sk-...`).
- **Model:** Pick from the fetched `/v1/models` list (e.g. `gpt-4o`, `o3-mini`) or type a custom model ID.

### 3. Google Gemini
- **Provider Type:** `Google Gemini`
- **API Key:** Generate a Gemini API key in Google AI Studio (starts with `AIza...`).
- **Model:** Pick a `generateContent`-capable model fetched from `v1beta/models` (e.g. `gemini-2.5-flash`) or type one manually.

### 4. OpenAI-Compatible (Custom)
Covers **OpenRouter, Groq, Together, Mistral, DeepSeek, Ollama, LM Studio**, and any server exposing OpenAI-compatible `/chat/completions` and `/models` endpoints:
- **Provider Type:** `OpenAI-Compatible (Custom)`
- **Base URL:** Enter the server base URL (or choose one from the **Presets** menu), for example:
  - OpenRouter: `https://openrouter.ai/api/v1`
  - Groq: `https://api.groq.com/openai/v1`
  - Together: `https://api.together.xyz/v1`
  - Mistral: `https://api.mistral.ai/v1`
  - DeepSeek: `https://api.deepseek.com/v1`
  - Ollama (local): `http://localhost:11434/v1`
  - LM Studio (local): `http://localhost:1234/v1`
- **API Key:** Enter your provider API key (leave blank for keyless local servers like Ollama or LM Studio).
- **Default Model:** Pick from the fetched model list or type the model identifier manually (e.g. `llama3.2`, `deepseek-chat`).

---

## General chat

Launch the app and type any question. Each launch starts a fresh chat. Open a previous conversation from the sidebar or press **⌘N** to start another.

Use the paperclip or **⌘O** to attach a PDF or text file. While attached, its extracted text goes to the selected provider with each request in that conversation. You can ask unrelated questions too. Click **×** to remove the file or start a new chat for a clean history.

---

## Floating Overlay & Full-Screen Support

- **Menu Bar Accessory App (`LSUIElement = YES` / `.accessory`)**: Runs without a Dock icon (`NSApp.setActivationPolicy(.accessory)`) and provides a menu bar status item (`MenuBarExtra`) to show/hide the chat window, start a new chat, open Settings, or quit.
- **Non-Activating Floating `NSPanel`**: Uses `FloatingChatPanel` (`[.nonactivatingPanel, .titled, .resizable, .closable, .miniaturizable]`, `isFloatingPanel = true`, `level = .floating`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`, `sharingType = .none`, `hidesOnDeactivate = false`) paired with `WindowAccessor` on SwiftUI views so the chatbot floats over all desktops and alongside full-screen apps without switching Spaces or appearing in screen captures, while remaining minimizable (`⌘M` or yellow minimize button).

---

## Keyboard Shortcuts

- **Fn + F6 + 6** — Hold Fn and F6, then tap 6 to show or hide the chat from any app. Leave Apple's Dynamic Island running in the menu bar. After quitting, launch it again to enable the shortcut.
- **Enter** — Send message
- **Shift + Enter** — Insert a new line
- **⌘N** — New chat
- **⌘O** — Attach a file (`.pdf` / `.txt`)
- **⌘M** — Minimize chat window
- **⌘R** — Regenerate last response
- **⌘.** — Stop streaming response
- **⌘,** — Open Settings

---

## Adding a New Provider

Adding a new AI backend requires only **two steps**:

1. **Create a provider file in `ApplesDynamicIsland/Providers/`** (e.g., `CohereProvider.swift`):
   - Define a static `ProviderKind` identifier:
     ```swift
     extension ProviderKind {
         static let myProvider = ProviderKind(rawValue: "my_provider")
     }
     ```
   - Implement `ChatProvider` (`streamChat(messages:model:systemPrompt:)` and `listModels()`), reusing `ProviderHTTPClient.streamSSE(...)` and `SSEStreamParser`.
   - Expose a `static let descriptor = ProviderDescriptor(...)` describing its display name, default URL, suggested models, and factory closure.

2. **Register the descriptor in `ApplesDynamicIsland/Providers/ProviderRegistry`** (`ApplesDynamicIsland/Providers/ChatProvider.swift`):
   ```swift
   static let allDescriptors: [ProviderDescriptor] = [
       AnthropicProvider.descriptor,
       OpenAIProvider.descriptor,
       GeminiProvider.descriptor,
       OpenAICompatibleProvider.descriptor,
       MyProvider.descriptor
   ]
   ```

The Settings screen, Keychain integration, conversation persistence, and bottom composer provider/model switcher pick up registered providers automatically.
