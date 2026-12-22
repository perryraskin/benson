import AppKit
import AVFoundation
import BlissUI
import Security
import ServiceManagement
import SettingsKit
import Speech
import SwiftUI

public struct SettingsView: SettingsContainer {
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    private enum FocusField: Hashable {
        case anthropicKey, openAIKey, customBaseURL, customModelID, customKey, jevKey, geminiDecisionKey, groqKey, fishAudioKey
        case wakeWord, manualCommand, newBlockedApp, cdpPort
    }

    @FocusState private var focusedField: FocusField?
    @State private var openAIInput: String = ""
    @State private var anthropicInput: String = ""
    @State private var customKeyInput: String = ""
    @State private var jevKeyInput: String = ""
    @State private var geminiDecisionKeyInput: String = ""
    @AppStorage(FishAudioSpeech.referenceKey) private var fishAudioReference = ""
    @AppStorage(FishAudioSpeech.speedKey) private var fishAudioSpeed = FishAudioSpeech.defaultSpeed
    @State private var fishAudioKeyInput = ""
    @State private var fishAudioStatus = ""
    @State private var showFishAudioConnection = false
    @State private var groqKeyInput: String = ""
    @State private var groqStatusNote: String = ""
    @State private var newBlockedAppInput: String = ""
    @State private var keyStatusNote: String = ""
    @State private var mcpCopiedNote: Bool = false
    @State private var manualCommand: String = ""
    @State private var selectedSettingsPage: String
    @State private var ollamaDetectedModels: [String] = []
    @State private var ollamaStatusNote: String = ""
    @State private var isDetectingOllama: Bool = false
    @State private var memoryClearedNote: Bool = false
    @State private var shortcutsClearedNote: Bool = false
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var launchAtLoginNote: String = ""

    public init(appState: AppState = .shared, initialPage: String = "Voice") {
        self.appState = appState
        _selectedSettingsPage = State(initialValue: initialPage)
    }

    private var isSetupNeeded: Bool {
        JarvisAppDelegate.needsSetup(
            providerChoice: appState.providerChoice,
            hasAnthropicKey: appState.hasAnthropicKey,
            hasOpenAIKey: appState.hasOpenAIKey,
            hasCustomKey: appState.hasCustomKey,
            customBaseURL: appState.customBaseURL,
            customModelID: appState.customModelID,
            hasAccessibility: appState.permissions.accessibility,
            hasScreenRecording: appState.permissions.screenRecording
        )
    }

    public var body: some View {
        SettingsHost(container: self) { context in
            settingsWindow(context)
        }
        .buttonStyle(SecondaryButtonStyle(compact: true))
        .toggleStyle(FlatCheckboxToggleStyle())
        .controlShape(.rounded)
        .frame(minWidth: 670, minHeight: 470)
        .onAppear {
            appState.refreshKeychainStatus()
            appState.isEarlybirdAvailable = EarlybirdLocalSTT.isAvailableOnDisk()
            appState.isSileroVADInstalled = SileroVADController.isModelCachedOnDisk()
            appState.isSmartTurnInstalled = SmartTurnController.isModelCachedOnDisk()
            appState.isSpeakerModelInstalled = SpeakerVerifierController.isModelCachedOnDisk()
            appState.isSpeakerEnrolled = SpeakerVerifierController.shared.isEnrolled
            appState.speakerEnrollProgress = SpeakerVerifierController.shared.isEnrolled
                ? SpeakerVerifierController.requiredEnrollmentPhrases
                : SpeakerVerifierController.shared.pendingEnrollmentCount(deviceID: WakeAndSTTManager.shared.microphoneUID)
            appState.isEnhancerModelInstalled = SpeechEnhancerController.isModelCachedOnDisk()
            ParakeetLocalSTT.shared.refreshInstallState()
            appState.refreshMemoryUsage()
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            refreshPermissions()
            dismissFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: .bensonSettingsPopoverClosed)) { _ in
            openAIInput = ""
            anthropicInput = ""
            customKeyInput = ""
            jevKeyInput = ""
            geminiDecisionKeyInput = ""
            fishAudioKeyInput = ""
            groqKeyInput = ""
            groqStatusNote = ""
            keyStatusNote = ""
        }
        .task {
            try? await Task.sleep(nanoseconds: 40_000_000)
            dismissFocus()

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !appState.permissions.microphone || !appState.permissions.accessibility || !appState.permissions.screenRecording {
                    refreshPermissions()
                }
            }
        }
    }

    public var settingsBody: some SettingsContent {
        SettingsGroup("General", systemImage: "gearshape") {
            generalCard.indexed("Startup", tags: ["launch at login"])
            sessionBar.indexed("Session", tags: ["new session", "wake listening"])
        }
        SettingsGroup("Model & Keys", systemImage: "key") {
            apiCard.indexed("Model & API Key", tags: ["OpenAI", "Anthropic", "Keychain", "reasoning"])
        }
        SettingsGroup("Voice", systemImage: "waveform") {
            voiceReplyCard.indexed("Voice Reply", tags: ["speech speed", "Fish Audio", "Darian", "voice preview"])
            card("Microphone") {
                MicrophoneControls(appState: appState)
            }.indexed("Microphone", tags: ["input", "calibrate", "gain", "far-field", "noise"])
            listeningCard.indexed("Listening", tags: ["wake word", "wake sensitivity", "voice engine", "Parakeet", "microphone"])
        }
        SettingsGroup("Privacy & Permissions", systemImage: "hand.raised") {
            privacyCard.indexed("Local Privacy Shield", tags: ["background mode", "blocked apps", "redaction"])
            permissionsAndTestCard.indexed("Permissions & Quick Command", tags: ["Accessibility", "Screen Recording", "microphone", "demo"])
        }
        SettingsGroup("Advanced", systemImage: "slider.horizontal.3") {
            card("Request Efficiency") {
                Toggle("Skip screenshots for simple navigation", isOn: $appState.skipNavigationScreenshot)
                Toggle("Drop screenshots from previous commands", isOn: $appState.dropEarlierCommandScreenshots)
                Toggle("Shorten long accessibility lists", isOn: $appState.trimAccessibilityList)
            }.indexed("Request Efficiency", tags: ["latency", "screenshots", "navigation", "accessibility"])
            card("Local Models") {
                LocalModelsSettingsPage(appState: appState, speaker: downloadSpeakerModel, enhancer: downloadEnhancerModel)
            }.indexed("Local Models", tags: ["download", "delete", "Parakeet", "Silero", "Smart Turn", "Voice ID", "echo"])
            advancedOptions.indexed("Advanced & Activity Log", tags: ["MCP", "log", "Ollama", "custom endpoint", "launch at login", "shortcuts"])
        }
    }

    private func settingsWindow(_ context: SettingsPresentationContext) -> some View {
        let groups = context.nodes.compactMap { context.groupConfiguration(for: $0) }
        let current = groups.first { $0.title == selectedSettingsPage } ?? groups.first

        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 27, height: 27)
                        .accessibilityHidden(true)
                    Text("Benson")
                        .font(.system(size: 17, weight: .semibold))
                }
                .padding(.horizontal, 8)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .accessibilityHidden(true)
                    TextField(
                        "Search settings",
                        text: context.searchText,
                        prompt: Text("Search settings").foregroundStyle(.secondary)
                    )
                    .textFieldStyle(.plain)
                    if context.isSearching {
                        Button("Clear search", systemImage: "xmark.circle.fill") {
                            context.searchText.wrappedValue = ""
                            context.navigationPath.wrappedValue = NavigationPath()
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))

                VStack(spacing: 4) {
                    ForEach(groups, id: \.id) { group in
                        sidebarItem(group, context: context)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 22)
            .frame(width: 206)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(.background)

            NavigationStack(path: context.navigationPath) {
                if context.isSearching {
                    settingsPage("Search Results") {
                        if context.searchResults.isEmpty {
                            ContentUnavailableView.search(text: context.searchText.wrappedValue)
                        } else {
                            context.searchContent
                        }
                    }
                    .navigationDestination(for: SettingsGroupConfiguration.self) { group in
                        settingsPage(group.title) { group.content }
                    }
                } else if let current {
                    settingsPage(current.title) { current.content }
                        .id(current.id)
                }
            }
        }
    }

    private func sidebarItem(_ group: SettingsGroupConfiguration, context: SettingsPresentationContext) -> some View {
        let selected = !context.isSearching && selectedSettingsPage == group.title
        return Button {
            selectedSettingsPage = group.title
            context.searchText.wrappedValue = ""
            context.navigationPath.wrappedValue = NavigationPath()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: group.systemImage ?? "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                Text(group.title)
                    .font(.callout.weight(selected ? .semibold : .medium))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 35)
            .background(Color.primary.opacity(selected ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func settingsPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title).font(.system(size: 23, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                content()
            }
            .frame(maxWidth: 650, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background {
            if colorScheme == .dark {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Color(white: 0.945)
            }
        }
    }

    private func dismissFocus() {
        focusedField = nil
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    // MARK: - Header

    private var generalCard: some View {
        card("Startup") {
            Toggle(isOn: Binding(
                get: { launchAtLogin },
                set: updateLaunchAtLogin
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Launch at Login")
                        .font(.callout.weight(.semibold))
                    Text(launchAtLoginNote.isEmpty ? "Start Benson automatically when you sign in to macOS" : launchAtLoginNote)
                        .font(.caption)
                        .foregroundStyle(launchAtLoginNote.isEmpty ? Color.secondary : Color.orange)
                }
            }
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginNote = ""
        } catch {
            launchAtLoginNote = "Requires running Benson.app (approve in System Settings -> Login Items)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private var hasMonthlyUsageStats: Bool {
        appState.monthlyUsageStats.totalInputTokens > 0
            || appState.monthlyUsageStats.totalCachedReadTokens > 0
            || appState.monthlyUsageStats.totalEstimatedUSD > 0
    }

    // MARK: - Session Quick Bar

    private var sessionBar: some View {
        let turns = max(1, appState.sessionTurnCount / 2)
        let hasHistory = appState.sessionTurnCount > 0
        return card("Session") {
            HStack(spacing: 10) {
                Image(systemName: hasHistory ? "bubble.left.and.bubble.right" : "bubble")
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
                Text(hasHistory
                     ? "Session active · \(turns) \(turns == 1 ? "turn" : "turns")"
                     : "Fresh session ready")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if !appState.drawings.isEmpty {
                    Button {
                        appState.clearDrawings()
                    } label: {
                        Label("Clear Drawings", systemImage: "eraser")
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .help("Clear on-screen drawings")
                }
                Button {
                    JarvisOrchestrator.shared.clearSession(showConfirmation: true)
                } label: {
                    Label("New Session", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(SecondaryButtonStyle(compact: true, accent: hasHistory))
                .help("Clear conversation context and start fresh (or say \"new session\")")
            }

            if let watcher = appState.activeWatcherSummary {
                Divider()
                HStack {
                    Label(watcher, systemImage: "eye.circle")
                        .font(.callout)
                        .lineLimit(1)
                        .help(watcher)
                    Spacer()
                    Button("Cancel Watcher") { LocalWatcherManager.shared.cancelAll() }
                }
            }

            if let reply = appState.lastReplyText, !reply.isEmpty {
                Divider()
                HStack {
                    Text("Last Reply").font(.callout)
                    Spacer()
                    Button("Show") { appState.recallLastReply() }
                        .accessibilityLabel("Show last reply")
                    Button("Copy") {
                        _ = SystemToolsEngine.shared.setClipboard(reply)
                    }
                    .accessibilityLabel("Copy last reply")
                }
            }
        }
    }

    // MARK: - API Keys (BYOK)

    private var apiCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsPanel {
                if appState.providerChoice == .custom {
                    HStack(spacing: 8) {
                        Image(systemName: "server.rack")
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Custom / Local Endpoint")
                                .font(.subheadline.weight(.medium))
                            Text(appState.customModelID.isEmpty ? appState.customBaseURL : appState.customModelID)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Use Cloud") {
                            appState.providerChoice = .anthropic
                        }
                        .controlSize(.mini)
                    }
                } else {
                    settingsMenu("Provider", selection: $appState.providerChoice,
                                 options: [.anthropic, .openAI]) { $0 == .anthropic ? "Anthropic" : "OpenAI" }
                        .onChange(of: appState.providerChoice) { _, _ in
                            keyStatusNote = ""
                            dismissFocus()
                        }
                    HStack {
                        Text("Model")
                        Spacer()
                        Text(appState.providerChoice == .openAI ? "GPT-6 Luna" : "Claude Haiku 5.5")
                            .fontWeight(.medium)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if appState.providerChoice != .custom {
                settingsPanel {
                    if appState.providerChoice == .openAI {
                        keyRow(
                            label: "OpenAI",
                            placeholder: "sk-...",
                            field: .openAIKey,
                            account: .openAI, isSaved: appState.hasOpenAIKey,
                            input: $openAIInput,
                            onSave: {
                                let status = KeychainStore.saveWithStatus(openAIInput, for: .openAI)
                                if status == errSecSuccess {
                                    openAIInput = ""
                                    appState.refreshKeychainStatus()
                                    keyStatusNote = "OpenAI key saved."
                                    dismissFocus()
                                } else {
                                    keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                                }
                            },
                            onClear: {
                                KeychainStore.delete(.openAI)
                                appState.refreshKeychainStatus()
                                keyStatusNote = "OpenAI key removed."
                                dismissFocus()
                            }
                        )
                    } else {
                        keyRow(
                            label: "Anthropic",
                            placeholder: "sk-ant-...",
                            field: .anthropicKey,
                            account: .anthropic, isSaved: appState.hasAnthropicKey,
                            input: $anthropicInput,
                            onSave: {
                                let status = KeychainStore.saveWithStatus(anthropicInput, for: .anthropic)
                                if status == errSecSuccess {
                                    anthropicInput = ""
                                    appState.refreshKeychainStatus()
                                    keyStatusNote = "Anthropic key saved."
                                    dismissFocus()
                                } else {
                                    keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                                }
                            },
                            onClear: {
                                KeychainStore.delete(.anthropic)
                                appState.refreshKeychainStatus()
                                keyStatusNote = "Anthropic key removed."
                                dismissFocus()
                            }
                        )
                    }
                    if !keyStatusNote.isEmpty {
                        Text(keyStatusNote)
                            .font(.callout)
                            .foregroundStyle(keyStatusNote.hasPrefix("Could not save") ? Color.orange : Color.secondary)
                    }
                }
            }

            settingsPanel {
                Text("Reasoning effort").font(.headline)
                SettingsTabs(title: "Reasoning effort", selection: $appState.reasoningEffort,
                             options: ReasoningEffortLevel.allCases, showsLevels: true) {
                    $0.rawValue.capitalized
                }
                HStack {
                    Text("Faster replies")
                    Spacer()
                    Text("More reasoning")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func keyRow(
        label: String,
        placeholder: String,
        field: FocusField,
        account: KeychainStore.Account,
        isSaved: Bool,
        input: Binding<String>,
        onSave: @escaping () -> Void,
        onClear: @escaping () -> Void
    ) -> some View {
        KeyControl(label: label, account: account, onAuthorized: appState.refreshKeychainStatus,
                   onClear: onClear) {
            HStack {
                SecureField(placeholder, text: input)
                    .textFieldStyle(CompactTextFieldStyle())
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: field)
                    .onSubmit {
                        if !input.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty { onSave() }
                    }
                Button("Save", action: onSave)
                    .buttonStyle(SettingsActionStyle())
                    .disabled(input.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .id(account)
        .id(isSaved)
    }

    // MARK: - Listening & Privacy

    private var listeningCard: some View {
        card("Listening") {
            Toggle("Listen for wake word", isOn: $appState.isWakeListeningEnabled)
                .toggleStyle(FlatSwitchToggleStyle(showsLabel: true))
                .onChange(of: appState.isWakeListeningEnabled) { _, enabled in
                    if enabled {
                        WakeAndSTTManager.shared.startListening()
                    } else {
                        WakeAndSTTManager.shared.stopListening()
                    }
                }
            Divider()
            HStack {
                Text("Wake Word")
                    .font(.subheadline)
                Spacer()
                TextField("benson", text: $appState.wakeWord)
                    .textFieldStyle(CompactTextFieldStyle())
                    .frame(width: 120)
                    .focused($focusedField, equals: .wakeWord)
            }

            settingsMenu("Wake Sensitivity", selection: $appState.wakeSensitivity,
                         options: WakeSensitivity.allCases, label: { $0.rawValue.capitalized })
            Group {
                if appState.wakeSensitivity == .strict {
                    Text("Only the exact wake word starts a session.")
                } else if !appState.isParakeetInstalled || !appState.sttMode.usesEarlybirdTriggerWhenAvailable {
                    Text("Use Earlybird with \(appState.parakeetModelChoice.shortName) installed to double-check similar names.")
                } else if appState.wakeSensitivity == .high {
                    Text("Both models can agree on a similar name. This may cause extra wakes.")
                } else {
                    Text("Parakeet checks similar names after a pause.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            // Selectable voice transcription engine (persisted across launches)
            VStack(alignment: .leading, spacing: 6) {
                settingsMenu(
                    "Voice Engine",
                    selection: $appState.sttMode,
                    options: STTProviderMode.allCases,
                    label: voiceEngineName
                )

                if appState.sttMode == .earlybird || appState.sttMode == .parakeet {
                    settingsMenu("Parakeet Model", selection: $appState.parakeetModelChoice,
                                 options: ParakeetModelChoice.allCases, label: { $0.displayName })
                        .disabled(appState.isParakeetDownloading)
                    if appState.isParakeetDownloading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(appState.parakeetStatusNote.isEmpty
                                 ? "Installing \(appState.parakeetModelChoice.shortName) (~630 MB)…"
                                 : appState.parakeetStatusNote)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    } else if appState.isParakeetInstalled {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.green)
                            Text("\(appState.parakeetModelChoice.shortName) ready · offline, stays ready while listening")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Remove", role: .destructive) {
                                ParakeetLocalSTT.shared.removeDownloadedModel()
                            }
                            .buttonStyle(DestructiveButtonStyle(compact: true))
                        }
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                            Text("Recommended: add \(appState.parakeetModelChoice.shortName) (~630 MB, $0) for ~2.5x better accuracy on casual speech")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Download") {
                                ParakeetLocalSTT.shared.downloadModel()
                            }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                        if !appState.parakeetStatusNote.isEmpty {
                            Text(appState.parakeetStatusNote)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    if !appState.isEarlybirdAvailable {
                        Text("Earlybird weights missing · using Apple Speech for live trigger")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                } else if appState.sttMode == .openAI {
                    if !appState.hasOpenAIKey {
                        Text("Add an OpenAI API key above (reuses the same key for gpt-4o-mini-transcribe).")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Uses gpt-4o-mini-transcribe (~$0.003/min). Only short command clips are sent.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if appState.sttMode == .groq {
                    keyRow(
                        label: "Groq Key",
                        placeholder: "gsk_... (whisper-large-v3-turbo)",
                        field: .groqKey,
                        account: .groq, isSaved: appState.hasGroqKey,
                        input: $groqKeyInput,
                        onSave: {
                            let status = KeychainStore.saveWithStatus(groqKeyInput, for: .groq)
                            if status == errSecSuccess {
                                groqKeyInput = ""
                                appState.refreshKeychainStatus()
                                groqStatusNote = ""
                                dismissFocus()
                            } else {
                                groqStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                            }
                        },
                        onClear: {
                            KeychainStore.delete(.groq)
                            appState.refreshKeychainStatus()
                            groqStatusNote = ""
                            dismissFocus()
                        }
                    )
                    if !groqStatusNote.isEmpty {
                        Text(groqStatusNote)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Uses Groq whisper-large-v3-turbo (~150-300 ms, ~$0.04/hr). Only short command clips are sent.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Uses built-in on-device Apple Speech Recognition (requires Speech permission).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

        }
    }

    private var voiceReplyCard: some View {
        settingsPanel {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Voice Reply")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 12)
                if appState.voiceReplyChoice != .off {
                    Button {
                        if appState.previewActive {
                            DarianTTSPlayer.shared.stop()
                        } else {
                            DarianTTSPlayer.shared.speak("Ready whenever you need me.",
                                                         voice: appState.voiceReplyChoice, preview: true)
                        }
                    } label: {
                        Label(appState.previewActive ? "Stop preview" : "Play preview",
                              systemImage: appState.previewActive ? "stop.fill" : "play.fill")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(!appState.previewActive && appState.speechState != .idle)
                }
            }
            .onChange(of: appState.voiceReplyChoice) { _, _ in
                if appState.previewActive { DarianTTSPlayer.shared.stop() }
            }
            Divider()
            settingsMenu(
                "Voice Provider",
                selection: $appState.voiceReplyChoice,
                options: DarianVoiceChoice.allCases,
                label: \.displayName
            )

            if appState.voiceReplyChoice == .fishAudio {
                Divider()
                HStack(spacing: 12) {
                    Text("Speech Speed")
                    Spacer(minLength: 8)
                    BlissSlider(
                        "Speech Speed",
                        value: $fishAudioSpeed,
                        in: FishAudioSpeech.speedRange,
                        step: 0.05,
                        valueLabel: { Text($0.formatted(.number.precision(.fractionLength(2))) + "×") }
                    )
                    .frame(maxWidth: 245)
                }
                Divider()
                fishAudioConnection
            } else if appState.voiceReplyChoice != .off && !DarianTTSPlayer.isInstalled(appState.voiceReplyChoice) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Optional Darian binaries are not bundled. Place them in Resources/Darian and rebuild to enable \(appState.voiceReplyChoice.displayName).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    if let url = URL(string: "https://github.com/AustinAWay/Darian-Voice") {
                        Link("Get Darian", destination: url)
                            .font(.caption)
                    }
                }
            }
        }
    }

    private var fishAudioConnection: some View {
        DisclosureGroup(isExpanded: $showFishAudioConnection) {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Voice ID") {
                    TextField("Fish Audio voice ID", text: $fishAudioReference)
                        .labelsHidden()
                        .font(.system(.callout, design: .monospaced))
                        .textFieldStyle(CompactTextFieldStyle())
                }
                keyRow(
                    label: "API Key",
                    placeholder: "Fish Audio API key",
                    field: .fishAudioKey,
                    account: .fishAudio, isSaved: appState.hasFishAudioKey,
                    input: $fishAudioKeyInput,
                    onSave: {
                        let status = KeychainStore.saveWithStatus(fishAudioKeyInput, for: .fishAudio)
                        if status == errSecSuccess {
                            fishAudioKeyInput = ""
                            appState.refreshKeychainStatus()
                            fishAudioStatus = ""
                            dismissFocus()
                        } else {
                            fishAudioStatus = KeychainStore.describeError(status)
                        }
                    },
                    onClear: {
                        KeychainStore.delete(.fishAudio)
                        appState.refreshKeychainStatus()
                        fishAudioStatus = ""
                    }
                )
                Text("Fish Audio receives reply text to generate speech.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !fishAudioStatus.isEmpty {
                    Text(fishAudioStatus).font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.top, 8)
        } label: {
            HStack {
                Text("Fish Audio Connection")
                Spacer()
                if appState.hasFishAudioKey && !fishAudioReference.isEmpty {
                    Label("Key saved", systemImage: "key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            if !appState.hasFishAudioKey || fishAudioReference.isEmpty {
                showFishAudioConnection = true
            }
        }
    }

    private var privacyCard: some View {
        card("Local Privacy Shield") {
            Toggle(isOn: $appState.backgroundModeEnabled) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Background Mode")
                        .font(.subheadline)
                    Text("Prefer background AX/scripts & restore your mouse cursor after clicks")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Toggle(isOn: $appState.enablePrivacyShield) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Local Privacy Shield")
                        .font(.subheadline)
                    let redNote = appState.lastRedactionCount > 0 ? " · Redacted \(appState.lastRedactionCount) item(s) last shot" : ""
                    Text("Hides blocked apps & masks keys, cards & passwords locally\(redNote)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if appState.enablePrivacyShield {
                VStack(alignment: .leading, spacing: 6) {
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(appState.excludedAppNamesList(), id: \.self) { app in
                            Button {
                                appState.removeExcludedApp(app)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(app)
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                            }
                            .buttonStyle(SmallPillButtonStyle(compact: true))
                            .accessibilityLabel("Stop hiding \(app)")
                        }
                    }

                    HStack(spacing: 6) {
                        TextField("Hide another app (e.g. Banking, WhatsApp)", text: $newBlockedAppInput)
                            .textFieldStyle(CompactTextFieldStyle())
                            .font(.caption)
                            .focused($focusedField, equals: .newBlockedApp)
                            .onSubmit(addBlockedApp)
                        Button("Hide", action: addBlockedApp)
                            .controlSize(.small)
                            .disabled(newBlockedAppInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    // MARK: - Permissions & Quick Test

    private var permissionsAndTestCard: some View {
        card("Permissions & Quick Command") {
            HStack(spacing: 6) {
                permButton("Mic", ok: appState.permissions.microphone) {
                    let status = AVCaptureDevice.authorizationStatus(for: .audio)
                    if status == .denied || status == .restricted {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(url)
                        }
                        refreshPermissions()
                    } else {
                        Task { _ = await WakeAndSTTManager.shared.requestPermissions() }
                    }
                }
                if !appState.isEarlybirdAvailable || !appState.sttMode.usesEarlybirdTriggerWhenAvailable {
                    permButton("Speech", ok: appState.permissions.speechRecognition) {
                        let status = SFSpeechRecognizer.authorizationStatus()
                        if status == .denied || status == .restricted {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition") {
                                NSWorkspace.shared.open(url)
                            }
                            refreshPermissions()
                        } else {
                            Task { _ = await WakeAndSTTManager.shared.requestSpeechPermission() }
                        }
                    }
                }
                permButton("Accessibility", ok: appState.permissions.accessibility) {
                    _ = AccessibilityEngine.shared.isTrusted(prompt: true)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                    refreshPermissions()
                }
                permButton("Screen", ok: appState.permissions.screenRecording) {
                    _ = ScreenVisionEngine.shared.requestScreenRecordingPermission()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                    refreshPermissions()
                }
            }

            HStack(spacing: 8) {
                TextField("Command (or press Option+Space anywhere)", text: $manualCommand)
                    .textFieldStyle(CompactTextFieldStyle())
                    .focused($focusedField, equals: .manualCommand)
                    .onSubmit(runManual)
                Button("Run", action: runManual)
                    .buttonStyle(SettingsActionStyle())
                    .disabled(manualCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if appState.phase == .acting || appState.phase == .thinking {
                    Button("Stop", role: .destructive) {
                        JarvisOrchestrator.shared.emergencyStop()
                    }
                    .buttonStyle(DestructiveButtonStyle(compact: true))
                }
            }

            HStack(spacing: 8) {
                Text("\(appState.notchBarHotkey.displayName): Notch bar · \(appState.abortHotkey.displayName): halt")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    PopoverMetricsState.shared.onRequestCloseSettingsPopover?()
                    appState.playOfflineDemoTour()
                } label: {
                    Label("Try Demo", systemImage: "play.circle")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(SecondaryButtonStyle(compact: true, accent: isSetupNeeded))
                .controlSize(.mini)
                .disabled(appState.phase != .sleeping || appState.pendingConfirmation != nil)
                .help("Preview Benson's orb, hand-drawn overlay, and reply card offline (no API key or permissions needed)")
            }
        }
    }

    private var advancedOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
                // Optional Local / Custom Model Endpoint (Vercel AI Gateway / Ollama / LM Studio / MLX / OpenRouter)
                Toggle("Use Local / Custom Endpoint (Vercel, Ollama, OpenRouter)", isOn: Binding(
                    get: { appState.providerChoice == .custom },
                    set: { appState.providerChoice = $0 ? .custom : .anthropic }
                ))
                if appState.providerChoice == .custom {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 5) {
                            presetChip("Ollama", url: "http://localhost:11434/v1", model: "qwen2.5vl:7b")
                            presetChip("LM Studio", url: "http://localhost:1234/v1", model: "local-model")
                            presetChip("MLX", url: "http://localhost:8080/v1", model: "mlx-community/Qwen2.5-VL-7B-Instruct-4bit")
                            presetChip("OpenRouter", url: "https://openrouter.ai/api/v1", model: "anthropic/claude-haiku-5-5")
                            Spacer()
                            Button {
                                detectOllamaModels()
                            } label: {
                                if isDetectingOllama {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("Detect Ollama")
                                        .font(.caption2.weight(.medium))
                                }
                            }
                            .controlSize(.mini)
                            .disabled(isDetectingOllama)
                        }
                        HStack(spacing: 5) {
                            presetChip(
                                "Vercel DeepSeek 1k/s",
                                url: "https://ai-gateway.vercel.sh/v1",
                                model: "deepseek/deepseek-v4.1-flash-1017-ultrafast"
                            )
                            .help("Vercel AI Gateway · deepseek-v4.1-flash-1017-ultrafast (~1,000 tok/s, requires Vercel AI Gateway API key)")
                            Spacer()
                        }
                        if !ollamaDetectedModels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(ollamaDetectedModels, id: \.self) { model in
                                        Button(model) {
                                            appState.customBaseURL = "http://localhost:11434/v1"
                                            appState.customModelID = model
                                            ollamaStatusNote = "Selected Ollama model: \(model)"
                                        }
                                        .font(.caption2.weight(.medium))
                                        .buttonStyle(SecondaryButtonStyle(compact: true))
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        } else if !ollamaStatusNote.isEmpty {
                            Text(ollamaStatusNote)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Text("Base URL")
                                .frame(width: 84, alignment: .leading)
                            TextField("http://localhost:11434/v1", text: $appState.customBaseURL)
                                .textFieldStyle(CompactTextFieldStyle())
                                .focused($focusedField, equals: .customBaseURL)
                        }
                        HStack(spacing: 8) {
                            Text("Model ID")
                                .frame(width: 84, alignment: .leading)
                            TextField("qwen2.5vl:7b", text: $appState.customModelID)
                                .textFieldStyle(CompactTextFieldStyle())
                                .focused($focusedField, equals: .customModelID)
                        }
                        settingsMenu("Coordinates", selection: $appState.customCoordinateSpace,
                                     options: ModelCoordinateSpace.allCases, label: { $0.displayName })
                        keyRow(
                            label: "API Key",
                            placeholder: "Required for cloud; optional for localhost",
                            field: .customKey,
                            account: .custom, isSaved: appState.hasCustomKey,
                            input: $customKeyInput,
                            onSave: {
                                let status = KeychainStore.saveWithStatus(customKeyInput, for: .custom)
                                if status == errSecSuccess {
                                    customKeyInput = ""
                                    appState.refreshKeychainStatus()
                                    keyStatusNote = "Custom key saved."
                                    dismissFocus()
                                } else {
                                    keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                                }
                            },
                            onClear: {
                                KeychainStore.delete(.custom)
                                appState.refreshKeychainStatus()
                                keyStatusNote = "Custom key removed."
                                dismissFocus()
                            }
                        )
                    }
                }

                Divider()

                // Optional Speed & Accuracy Helpers
                VStack(alignment: .leading, spacing: 8) {
                    Text("Optional Speed & Accuracy Helpers")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 4) {
                        keyRow(
                            label: "Gemini Dec 2",
                            placeholder: "Optional Google AI Studio key",
                            field: .geminiDecisionKey,
                            account: .geminiDecision, isSaved: appState.hasGeminiDecisionKey,
                            input: $geminiDecisionKeyInput,
                            onSave: {
                                let status = KeychainStore.saveWithStatus(geminiDecisionKeyInput, for: .geminiDecision)
                                if status == errSecSuccess {
                                    geminiDecisionKeyInput = ""
                                    appState.refreshKeychainStatus()
                                    keyStatusNote = "Gemini Decision 2 key saved."
                                    dismissFocus()
                                } else {
                                    keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                                }
                            },
                            onClear: {
                                KeychainStore.delete(.geminiDecision)
                                appState.refreshKeychainStatus()
                                keyStatusNote = "Gemini Decision 2 key removed."
                                dismissFocus()
                            }
                        )
                        let geminiNote = appState.hasGeminiDecisionKey
                            ? "Active · ~140 ms side-talk filter, faster button picking & injection guard" + (appState.geminiDecisionCallsCount > 0 ? " (\(appState.geminiDecisionCallsCount) calls)" : "")
                            : "Optional · filters background chatter, picks buttons faster & checks for prompt injection"
                        Text(geminiNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        keyRow(
                            label: "Jev Turbo",
                            placeholder: "Optional TypeSafe Jev key",
                            field: .jevKey,
                            account: .jev, isSaved: appState.hasJevKey,
                            input: $jevKeyInput,
                            onSave: {
                                let status = KeychainStore.saveWithStatus(jevKeyInput, for: .jev)
                                if status == errSecSuccess {
                                    jevKeyInput = ""
                                    appState.refreshKeychainStatus()
                                    keyStatusNote = "Jev Turbo key saved."
                                    dismissFocus()
                                } else {
                                    keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                                }
                            },
                            onClear: {
                                KeychainStore.delete(.jev)
                                appState.refreshKeychainStatus()
                                keyStatusNote = "Jev Turbo key removed."
                                dismissFocus()
                            }
                        )
                        let jevNote = appState.hasJevKey
                            ? "Active · ~90 ms icon finder, side-talk filter & injection guard" + (appState.jevCallsCount > 0 ? " (\(appState.jevCallsCount) calls)" : "")
                            : "Optional · finds unlabeled icons faster, filters side-talk & checks for prompt injection"
                        Text(jevNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $appState.autoEffortBump) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Auto-Boost Effort When Stuck")
                        Text("Temporarily bumps reasoning to Medium if a step stalls")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                // Audio, VAD & Push-to-Talk
                Toggle("Subtle Sound Chimes", isOn: $appState.enableChimes)

                if appState.voiceReplyChoice != .off {
                    Toggle(isOn: $appState.enableTTSBargeIn) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Interrupt While Speaking")
                            Text("Cut off Benson mid-reply by speaking (echo cancellation)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Toggle(isOn: $appState.useSileroVAD) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Smart Speech Detection (Recommended)")
                            Text(sileroVADSubtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if appState.useSileroVAD && !appState.isSileroVADInstalled {
                        if appState.isSileroVADDownloading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Button("Download (~2 MB)") {
                                SileroVADController.shared.downloadAndLoad()
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Toggle(isOn: $appState.useSmartTurn) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Smart Turn Detection (Beta)")
                            Text(smartTurnSubtitle)
                                .font(.caption2)
                                .foregroundStyle(appState.smartTurnStatusNote.hasPrefix("Download failed") ? Color.orange : Color.secondary)
                        }
                    }
                    if !appState.isSmartTurnInstalled {
                        if appState.isSmartTurnDownloading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Button("Download (~16 MB)") {
                                SmartTurnController.shared.downloadAndLoad()
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                speakerVerifierRow
                speechEnhancerRow

                Toggle(isOn: $appState.useDeepEscalation) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Deep Model Escalation")
                        Text("Escalate hard/stuck turns to Sonnet 5.5 / Sol (otherwise stays fast-only).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $appState.useOpenAIFastMode) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("OpenAI Fast Mode")
                        Text("Uses service_tier: fast on OpenAI (~2x token cost).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $appState.useOpenAIWebSocket) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("OpenAI WebSocket Mode (Beta)")
                        Text("Persistent connection with store: false (auto-falls back to REST).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $appState.useSpeculativeTriageOverlap) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Speculative Open-Mic Overlap")
                        Text("Starts buffered LLM stream alongside open-mic triage (~120-170 ms faster).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    settingsMenu(
                        "Push-to-Talk",
                        selection: $appState.pushToTalkTrigger,
                        options: PushToTalkTrigger.allCases,
                        label: \.displayName
                    )
                    if appState.pushToTalkTrigger != .off {
                        HStack(spacing: 8) {
                            Text("PTT Mode")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 84, alignment: .leading)
                            settingsSegments(
                                "PTT Mode",
                                selection: $appState.pushToTalkMode,
                                options: PushToTalkMode.allCases,
                                label: \.displayName
                            )
                        }
                    }
                }

                Divider()

                Toggle(isOn: $appState.preferActiveWindowCrop) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Crop Screenshots to Active Window")
                        Text("Faster & ~40% cheaper vision tokens (off = full display context)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Stepper(
                    "Keep last \(appState.screenshotHistoryTurns) screenshot\(appState.screenshotHistoryTurns == 1 ? "" : "s") in context",
                    value: $appState.screenshotHistoryTurns,
                    in: 1...10
                )
                Toggle(isOn: $appState.enableShellAndAppleScript) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Instant App & Tab Shortcuts")
                        Text("Switches and reuses browser tabs fast (terminal commands still ask first)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .center, spacing: 8) {
                    Toggle(isOn: $appState.enableBrowserCDP) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Background Browser Control (CDP)")
                            Text("Optional · lets Brave, Chrome or Arc run in background tabs (needs debug port)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if appState.enableBrowserCDP {
                        TextField("9222", value: $appState.cdpPort, format: .number)
                            .textFieldStyle(CompactTextFieldStyle())
                            .frame(width: 60)
                            .focused($focusedField, equals: .cdpPort)
                            .help("Local debugging port (default 9222)")
                    }
                }
                Toggle(isOn: $appState.requireVoiceConfirmation) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Confirm Before Risky Actions")
                        Text("Asks you to click Confirm (or say \"confirm\") before deleting, sending, or running commands")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                // C17a: Stealth on Screen Share
                Toggle(isOn: $appState.stealthOnScreenShare) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Stealth on Screen Share")
                        Text("Hide Benson orb, status pill & HUD drawings during Zoom/Meet/Discord shares")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                // C17b: Configurable Hotkeys
                settingsMenu(
                    "Notch Bar Hotkey",
                    selection: $appState.notchBarHotkey,
                    options: NotchBarHotkey.allCases,
                    label: \.displayName
                )
                settingsMenu(
                    "Abort Hotkey",
                    selection: $appState.abortHotkey,
                    options: AbortHotkey.allCases,
                    label: \.displayName
                )

                // C9: Opt-In On-Device System Audio Ear (default OFF, RAM-only, strictly on-demand!)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $appState.enableSystemAudioEar) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Remember Recent Mac Audio")
                            Text("Optional · private RAM-only buffer (cleared on sleep; only transcribed when asked)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if appState.enableSystemAudioEar {
                        HStack(spacing: 8) {
                            Text("Buffer")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 52, alignment: .leading)
                            settingsSegments(
                                "Buffer Duration",
                                selection: $appState.systemAudioBufferSeconds,
                                options: [30, 60, 90, 120, 180]
                            ) { "\($0)s" }
                        }
                    }
                }

                // C17c: Opt-In Local Personal Memory (`memory.md`)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Personal Memory (memory.md)")
                            .font(.subheadline)
                        Text(memoryClearedNote ? "Memory cleared." : "Say \"Benson, remember that…\" · 0 tokens when empty")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open") {
                        JarvisMemoryStore.shared.openInDefaultEditor()
                    }
                    .controlSize(.small)
                    Button("Clear", role: .destructive) {
                        JarvisMemoryStore.shared.clear()
                        memoryClearedNote = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            memoryClearedNote = false
                        }
                    }
                    .controlSize(.small)
                }

                // Opt-In Local Voice Shortcuts (`shortcuts.md`)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Voice Shortcuts (shortcuts.md)")
                            .font(.subheadline)
                        Text(shortcutsClearedNote ? "Shortcuts cleared." : "Say \"when I say <phrase>, <action>\" · 0 I/O when empty")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open") {
                        JarvisShortcutStore.shared.openInDefaultEditor()
                    }
                    .controlSize(.small)
                    Button("Clear", role: .destructive) {
                        JarvisShortcutStore.shared.clear()
                        shortcutsClearedNote = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            shortcutsClearedNote = false
                        }
                    }
                    .controlSize(.small)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MCP Server (`Benson --mcp`)")
                            .font(.subheadline)
                        Text("Drive Benson safely from Claude Code, Cursor, or Codex")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(mcpCopiedNote ? "Copied!" : "Copy Config") {
                        _ = SystemToolsEngine.shared.setClipboard(JarvisMCPServer.mcpConfigSnippet())
                        mcpCopiedNote = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_800_000_000)
                            mcpCopiedNote = false
                        }
                    }
                    .controlSize(.small)
                }

                HStack {
                    Text("Browser: \(SystemToolsEngine.defaultBrowserName()) · Msgs: \(appState.sessionTurnCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if hasMonthlyUsageStats {
                        Button("Reset 30d") { appState.resetMonthlyUsage() }
                            .controlSize(.mini)
                    }
                    if !appState.recentLog.isEmpty {
                        Button("Clear Log") { appState.clearLogs() }
                            .controlSize(.mini)
                            .help("Clear the activity log (in memory and on disk)")
                    }
                    Button("Refresh") { refreshPermissions() }
                        .controlSize(.mini)
                        .help("Refresh macOS permissions and RAM usage")
                }

                if !appState.recentLog.isEmpty {
                    Text(appState.recentLog.suffix(8).joined(separator: "\n"))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
        }
        .font(.subheadline)
    }

    // MARK: - Helpers

    private func settingsSegments<Option: Hashable>(
        _ title: String,
        selection: Binding<Option>,
        options: [Option],
        label: @escaping (Option) -> String
    ) -> some View {
        SettingsTabs(title: title, selection: selection, options: options, label: label)
    }

    private func voiceEngineName(_ mode: STTProviderMode) -> String {
        switch mode {
        case .earlybird: return appState.isParakeetInstalled ? "Earlybird + Parakeet ($0)" : "Earlybird (Fast, $0)"
        case .parakeet: return "\(appState.parakeetModelChoice.shortName) ($0, Best Offline)"
        case .appleLocal: return "Apple Speech ($0, Built-in)"
        case .openAI: return "OpenAI Cloud (Accurate)"
        case .groq: return "Groq Whisper Turbo (Fast Cloud)"
        }
    }

    private func settingsMenu<Option: Hashable>(
        _ title: String,
        selection: Binding<Option>,
        options: [Option],
        label: @escaping (Option) -> String
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .fixedSize()
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            SettingsDropdown(title: title, selection: selection, options: options, label: label)
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        settingsPanel {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Divider()
            content()
        }
    }

    private func settingsPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colorScheme == .dark ? Color(white: 0.18) : .white,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func permButton(_ title: String, ok: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ok ? .green : .orange)
            }
        }
        .buttonStyle(SecondaryButtonStyle(compact: true))
        .help(ok ? "\(title) granted" : "Click to grant \(title)")
    }

    private var sileroVADSubtitle: String {
        if !appState.useSileroVAD {
            return "Off · using basic local volume detection"
        }
        if appState.isSileroVADLoaded {
            return "Silero VAD active · ignores keyboard clicks & background noise"
        }
        if appState.isSileroVADInstalled {
            return "Silero VAD installed · activates automatically when listening"
        }
        return "Silero VAD not downloaded yet · using basic fallback"
    }

    private var smartTurnSubtitle: String {
        if !appState.smartTurnStatusNote.isEmpty {
            return appState.smartTurnStatusNote
        }
        if !appState.useSmartTurn {
            return "Off · optional ~16 MB model that hears when you finished a thought"
        }
        if appState.isSmartTurnLoaded {
            return "Smart Turn v3.2 active · waits longer mid-thought, replies faster when done"
        }
        if appState.isSmartTurnInstalled {
            return "Smart Turn v3.2 installed · activates automatically when listening"
        }
        return "Not downloaded yet · click Download (~16 MB) to enable (using timers for now)"
    }

    private var speakerVerifierRow: some View {
        let speakerSupported = SpeakerVerifierController.isSupportedOnThisOS
        return HStack(spacing: 8) {
            Toggle(isOn: $appState.useSpeakerVerification) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Voice ID (Speaker Verification, Beta)")
                    Text(speakerVerifierSubtitle)
                        .font(.caption2)
                        .foregroundStyle(speakerStatusIsWarning ? Color.orange : Color.secondary)
                }
            }
            .disabled(!speakerSupported)
            if speakerSupported {
                speakerVerifierActionControl
            }
        }
    }

    @ViewBuilder
    private var speakerVerifierActionControl: some View {
        if !appState.isSpeakerModelInstalled {
            if appState.isSpeakerDownloading {
                ProgressView().controlSize(.mini)
            } else {
                Button("Download (~8 MB)") {
                    downloadSpeakerModel()
                }
                .controlSize(.mini)
            }
        } else if !appState.isSpeakerEnrolled {
            if appState.isSpeakerEnrollingPhrase {
                ProgressView().controlSize(.mini)
            } else {
                Button("Record phrase (\(appState.speakerEnrollProgress)/\(SpeakerVerifierController.requiredEnrollmentPhrases))") {
                    recordSpeakerEnrollmentPhrase()
                }
                .controlSize(.mini)
            }
        } else {
            Button("Clear", role: .destructive) {
                SpeakerVerifierController.shared.clearProfile()
                appState.isSpeakerEnrolled = false
                appState.speakerEnrollProgress = 0
                appState.speakerStatusNote = ""
            }
            .controlSize(.mini)
        }
    }

    private func downloadSpeakerModel() {
        Task { @MainActor in
            appState.isSpeakerDownloading = true
            let ok = await SpeakerVerifierController.shared.downloadModelIfNeeded { msg in
                appState.speakerStatusNote = msg
            }
            let verifier = SpeakerVerifierController.shared
            appState.isSpeakerDownloading = verifier.isDownloading
            appState.isSpeakerModelInstalled = verifier.isModelInstalled
            appState.isSpeakerEnrolled = verifier.isEnrolled
            if ok && verifier.statusNote.isEmpty {
                appState.speakerStatusNote = ""
            }
        }
    }

    private func recordSpeakerEnrollmentPhrase() {
        Task { @MainActor in
            guard WakeAndSTTManager.shared.isRunning else {
                appState.speakerStatusNote = "Enable wake listening and Microphone access to record."
                return
            }
            let previousCount = appState.speakerEnrollProgress
            appState.isSpeakerEnrollingPhrase = true
            appState.speakerStatusNote = ""
            let result = await WakeAndSTTManager.shared.captureSpeakerEnrollmentSample()
            appState.isSpeakerEnrollingPhrase = false
            appState.speakerEnrollProgress = result.enrolledCount
            appState.isSpeakerEnrolled = SpeakerVerifierController.shared.isEnrolled || result.completed
            if result.completed {
                appState.speakerStatusNote = ""
            } else if result.enrolledCount == previousCount {
                appState.speakerStatusNote = "Could not capture phrase · speak clearly and try again."
            }
        }
    }

    private var speechEnhancerRow: some View {
        let enhancerSupported = SystemAudioLoopback.isSupported
        return HStack(spacing: 8) {
            Toggle(isOn: $appState.useSpeechEnhancement) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Speaker Echo Cancellation (LocalVQE, Beta)")
                    Text(speechEnhancerSubtitle)
                        .font(.caption2)
                        .foregroundStyle(enhancerStatusIsWarning ? Color.orange : Color.secondary)
                }
            }
            .disabled(!enhancerSupported)
            if enhancerSupported && !appState.isEnhancerModelInstalled {
                if appState.isEnhancerDownloading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("Download (~19 MB)") {
                        downloadEnhancerModel()
                    }
                    .controlSize(.mini)
                }
            }
        }
    }

    private func downloadEnhancerModel() {
        Task { @MainActor in
            appState.isEnhancerDownloading = true
            let ok = await SpeechEnhancerController.shared.downloadModelIfNeeded { msg in
                appState.enhancerStatusNote = msg
            }
            let enhancer = SpeechEnhancerController.shared
            appState.isEnhancerDownloading = enhancer.isDownloading
            appState.isEnhancerModelInstalled = enhancer.isModelInstalled
            if ok && enhancer.statusNote.isEmpty {
                appState.enhancerStatusNote = ""
            }
        }
    }

    private var speakerStatusIsWarning: Bool {
        let note = appState.speakerStatusNote.lowercased()
        return note.contains("failed") || note.contains("blocked") || note.contains("could not")
            || note.contains("requires") || note.contains("enable wake listening")
    }

    private var speakerVerifierSubtitle: String {
        if !SpeakerVerifierController.isSupportedOnThisOS {
            return "Requires macOS 15+"
        }
        if !appState.speakerStatusNote.isEmpty {
            return appState.speakerStatusNote
        }
        if appState.isSpeakerEnrollingPhrase {
            return "Listening (~2.8s)… speak naturally in your normal voice."
        }
        if appState.isSpeakerEnrolled {
            return "Enrolled · stores only a ~1 KB local fingerprint, zero audio saved."
        }
        return "Stores only a ~1 KB local fingerprint, zero audio saved."
    }

    private var enhancerStatusIsWarning: Bool {
        let note = appState.enhancerStatusNote.lowercased()
        return note.contains("failed") || note.contains("blocked") || note.contains("requires")
    }

    private var speechEnhancerSubtitle: String {
        if !SystemAudioLoopback.isSupported {
            return "Requires macOS 14.2+"
        }
        if !appState.enhancerStatusNote.isEmpty {
            return appState.enhancerStatusNote
        }
        return "Cancels loud laptop-speaker media while active."
    }

    private func presetChip(_ title: String, url: String, model: String) -> some View {
        let isSelected = appState.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) == url
        return Button(title) {
            appState.customBaseURL = url
            appState.customModelID = model
            ollamaStatusNote = ""
            dismissFocus()
        }
        .font(.caption2.weight(isSelected ? .semibold : .medium))
        .buttonStyle(SecondaryButtonStyle(compact: true))
        .tint(isSelected ? Color.accentColor : nil)
        .controlSize(.mini)
    }

    private func detectOllamaModels() {
        guard !isDetectingOllama else { return }
        isDetectingOllama = true
        ollamaStatusNote = ""
        Task { @MainActor in
            defer { isDetectingOllama = false }
            guard let url = URL(string: "http://localhost:11434/api/tags") else { return }
            var req = URLRequest(url: url)
            req.timeoutInterval = 3.0
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let models = obj["models"] as? [[String: Any]] else {
                    ollamaDetectedModels = []
                    ollamaStatusNote = "Ollama not reachable at localhost:11434"
                    return
                }
                let names = models.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
                ollamaDetectedModels = names
                if let first = names.first {
                    appState.customBaseURL = "http://localhost:11434/v1"
                    if appState.customModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        appState.customModelID = first
                    }
                    ollamaStatusNote = "Found \(names.count) Ollama model(s)"
                } else {
                    ollamaStatusNote = "Ollama running, but no models pulled yet"
                }
            } catch {
                ollamaDetectedModels = []
                ollamaStatusNote = "Ollama not running on localhost:11434"
            }
        }
    }

    private func addBlockedApp() {
        let name = newBlockedAppInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        appState.addExcludedApp(name)
        newBlockedAppInput = ""
        dismissFocus()
    }

    private func runManual() {
        let cmd = manualCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        manualCommand = ""
        dismissFocus()
        StageTimingRecorder.shared.beginTurn(source: "typed", wordCount: cmd.split(whereSeparator: { $0.isWhitespace }).count)
        StageTimingRecorder.shared.mark(.dispatch)
        JarvisOrchestrator.shared.handleUserCommand(cmd)
    }

    private func refreshPermissions() {
        let wasMic = appState.permissions.microphone
        let wasSpeech = appState.permissions.speechRecognition
        let micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let speechGranted = SFSpeechRecognizer.authorizationStatus() == .authorized
        appState.permissions.microphone = micGranted
        appState.permissions.speechRecognition = speechGranted
        let canUseEarlybirdOnly = EarlybirdLocalSTT.isAvailableOnDisk()
            && appState.sttMode.usesEarlybirdTriggerWhenAvailable
        if micGranted && (speechGranted || canUseEarlybirdOnly)
            && appState.isWakeListeningEnabled
            && !WakeAndSTTManager.shared.isRunning
            && (!wasMic || (!wasSpeech && speechGranted)) {
            WakeAndSTTManager.shared.startListening()
        }
        let axTrusted = AccessibilityEngine.shared.isTrusted(prompt: false)
        appState.permissions.accessibility = axTrusted
        appState.permissions.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
        if axTrusted {
            InputInjector.shared.startHardwareMonitor()
        }
        appState.refreshMemoryUsage()
    }
}

private struct SettingsActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(scheme == .dark ? Color.black : .white)
            .padding(.horizontal, 13)
            .frame(height: 32)
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 10))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

private struct MicrophoneControls: View {
    @ObservedObject var appState: AppState
    @AppStorage("jarvis.autoGain") private var gain = true
    @AppStorage("jarvis.farField") private var far = true
    @AppStorage("jarvis.micUID") private var uid = ""
    @State private var devices: [Microphone] = []
    @State private var current: Microphone?
    @State private var measuring = false
    @State private var result = ""
    private let manager = WakeAndSTTManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Input")
                Spacer()
                SettingsDropdown(title: "Input", selection: Binding(get: { uid }, set: {
                    result = ""
                    manager.selectMicrophone($0)
                }), options: [""] + devices.map(\.uid)) { id in
                    id.isEmpty ? "System Default" : devices.first { $0.uid == id }?.name ?? "Unavailable"
                }
                .disabled(measuring)
            }
            if let current, appState.isWakeListeningEnabled {
                Text("Using " + current.name)
                    .font(.caption).foregroundStyle(!uid.isEmpty && current.uid != uid ? Color.orange : Color.secondary)
            }
            LiveMicRow(enabled: appState.isWakeListeningEnabled,
                       permitted: appState.permissions.microphone,
                       speaking: appState.speechState != .idle)

            Divider()
            Toggle("Automatic gain", isOn: $gain)
                .onChange(of: gain) { _, _ in manager.updateMicrophoneOptions() }
            Toggle("Far-field listening", isOn: $far)
                .onChange(of: far) { _, _ in manager.updateMicrophoneOptions() }
            Text("Far-field mode picks up softer speech. Turn it off if background voices wake Benson.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Text(measuring ? "Measuring room noise… Stay quiet." : result.isEmpty ? "Stay quiet for 3 seconds to measure room noise." : result)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Calibrate") { measuring = true }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(measuring || current == nil || !appState.isWakeListeningEnabled || !appState.permissions.microphone || appState.speechState != .idle)
            }
        }
        .toggleStyle(FlatSwitchToggleStyle(showsLabel: true))
        .task(id: measuring) {
            guard measuring else { return }
            let floor = await manager.calibrateMicrophone()
            guard !Task.isCancelled else { return }
            result = floor.map { String(format: "Calibrated · Room noise %.0f dBFS", 20 * log10($0)) }
                ?? "Couldn’t measure the room. Check the mic and retry in quiet."
            measuring = false
        }
        .task {
            while !Task.isCancelled {
                let list = Microphone.inputs()
                if devices != list { devices = list }
                if current != manager.activeMicrophone {
                    current = manager.activeMicrophone
                    result = ""
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct LiveMicRow: View {
    let enabled: Bool
    let permitted: Bool
    let speaking: Bool
    @ObservedObject private var metrics = PopoverMetricsState.shared
    @State private var levels = Array(repeating: Float.zero, count: 30)
    @State private var detected = false

    private var status: String {
        if !enabled { return "Wake word off" }
        if !permitted { return "Microphone permission needed" }
        if detected { return "Wake word detected" }
        if speaking { return "Voice reply active" }
        return metrics.lastHeardPreview.isEmpty ? "Waiting for speech" : "Heard “" + metrics.lastHeardPreview + "”"
    }

    var body: some View {
        HStack(spacing: 12) {
            Canvas { context, size in
                for (index, level) in levels.enumerated() {
                    let height = 3 + 23 * CGFloat(min(1, max(0, level))).squareRoot()
                    let rect = CGRect(x: CGFloat(index) * 4, y: (size.height - height) / 2, width: 2.5, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.25), with: .foreground)
                }
            }
            .frame(width: 120, height: 28)
            .accessibilityHidden(true)
            Text(status)
                .font(.callout)
                .foregroundStyle(detected ? Color.primary : .secondary)
                .lineLimit(2)
                .truncationMode(.head)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .task(id: enabled && permitted && metrics.isVisible) {
            levels = Array(repeating: 0, count: 30)
            guard enabled && permitted && metrics.isVisible else { return }
            while !Task.isCancelled {
                levels.removeFirst()
                levels.append(metrics.micLevel)
                try? await Task.sleep(for: .milliseconds(70))
            }
        }
        .task(id: metrics.lastWake) {
            detected = false
            guard let date = metrics.lastWake else { return }
            let remaining = 2.5 + date.timeIntervalSinceNow
            guard remaining > 0 else { return }
            detected = true
            try? await Task.sleep(for: .seconds(remaining))
            if !Task.isCancelled { detected = false }
        }
    }
}

private struct KeyControl<Entry: View>: View {
    let label: String
    let account: KeychainStore.Account
    let onAuthorized: () -> Void
    let onClear: () -> Void
    @ViewBuilder let entry: () -> Entry
    @State private var access: KeychainStore.Availability?
    @State private var confirming = false
    @State private var denied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(label, systemImage: access == .locked ? "lock" : "key").font(.headline)
                Spacer()
                if access == .ready || access == .locked {
                    Menu {
                        Button("Remove key…", role: .destructive) { confirming = true }
                    } label: {
                        Label("Key options", systemImage: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .labelsHidden()
                    .labelStyle(.iconOnly)
                    .fixedSize()
                    .confirmationDialog("Remove the " + label + " key from Keychain?", isPresented: $confirming,
                                        titleVisibility: .visible) {
                        Button("Remove key", role: .destructive) {
                            onClear()
                            access = KeychainStore.availability(account)
                        }
                    }
                }
            }
            switch access {
            case .locked:
                HStack {
                    Text(denied ? "Key saved. Benson still needs access." : "Key saved. Allow Benson to read it from macOS Keychain.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Authorize access") {
                        denied = !KeychainStore.authorize(account)
                        access = KeychainStore.availability(account)
                        onAuthorized()
                    }
                    .buttonStyle(SettingsActionStyle())
                }
            case .ready:
                Label("Saved in Keychain and ready to use", systemImage: "checkmark.circle")
            case .missing:
                Text("No key saved")
                entry()
            case .unavailable:
                HStack {
                    Text("Keychain unavailable")
                    Button("Retry") { access = KeychainStore.availability(account) }
                }
            case nil:
                Text("Checking Keychain…")
            }
        }
        .onAppear { access = KeychainStore.availability(account) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            access = KeychainStore.availability(account)
        }
    }
}

private struct SettingsDropdown<Option: Hashable>: View {
    let title: String
    @Binding var selection: Option
    let options: [Option]
    let label: (Option) -> String
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    if option == selection {
                        Label(label(option), systemImage: "checkmark")
                    } else {
                        Text(label(option))
                    }
                }
                .accessibilityAddTraits(option == selection ? .isSelected : [])
            }
        } label: {
            HStack(spacing: 16) {
                Text(label(selection))
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 78, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 34)
            .background(Color.primary.opacity(hovering ? 0.10 : 0.055),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }
}

private struct SettingsTabs<Option: Hashable>: View {
    let title: String
    @Binding var selection: Option
    let options: [Option]
    var showsLevels = false
    let label: (Option) -> String
    @Namespace private var indicator
    @State private var hovered: Option?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.element) { index, option in
                tab(option, index: index)
            }
        }
        .padding(4)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(reduceMotion ? nil : .smooth(duration: 0.19), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func tab(_ option: Option, index: Int) -> some View {
        let selected = selection == option
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let ink = scheme == .dark ? Color.white : Color(white: 0.10)
        return Button {
            selection = option
        } label: {
            VStack(spacing: 5) {
                if showsLevels {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(options.indices, id: \.self) { bar in
                            Capsule()
                                .frame(width: 3, height: CGFloat(5 + 3 * bar))
                                .opacity(bar <= index ? 1 : 0.2)
                        }
                    }
                    .accessibilityHidden(true)
                }
                Text(label(option))
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(selected ? (scheme == .dark ? Color.black : .white) : ink.opacity(0.8))
            .frame(maxWidth: .infinity, minHeight: showsLevels ? 54 : 30)
            .background {
                if selected {
                    shape.fill(ink).matchedGeometryEffect(id: "selection", in: indicator)
                } else if hovered == option {
                    shape.fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = option }
            else if hovered == option { hovered = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
