import AppKit
import Combine
import SwiftUI

public extension Notification.Name {
    static let bensonSettingsPopoverClosed = Notification.Name("com.kenveroworks.benson.settingsPopoverClosed")
    static let bensonOpenSettingsPopover = Notification.Name("com.kenveroworks.benson.openSettingsPopover")
}

@MainActor
public final class JarvisAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []
    private var memTimer: Task<Void, Never>?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let state = AppState.shared

        setupMenuBar()
        HUDOverlayController.shared.start(appState: state)
        HUDOverlayController.shared.onReplyHoverChanged = { paused in
            AppState.shared.setReplyHoverPaused(paused)
        }
        StatusPillController.shared.start(appState: state)

        WakeAndSTTManager.shared.onCommandReady = { command, fromOpenSession in
            JarvisOrchestrator.shared.handleUserCommand(command, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSteeringNote = { note, fromOpenSession in
            JarvisOrchestrator.shared.injectSteeringNote(note, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSpeculativeTarget = { target in
            JarvisOrchestrator.shared.handleSpeculativeTarget(target)
        }
        WakeAndSTTManager.shared.onSpeculativeDraftReady = { draft, fromOpenSession in
            JarvisOrchestrator.shared.startSpeculativeDraft(draft, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSpeculativeDraftCancelled = {
            JarvisOrchestrator.shared.cancelSpeculativeDraft()
        }
        WakeAndSTTManager.shared.onSpeechOnset = {
            JarvisOrchestrator.shared.prewarmActiveProvider()
        }
        WakeAndSTTManager.shared.onPerceptionWarmup = { partialCommand in
            JarvisOrchestrator.shared.warmTurn1Perception(partialCommand: partialCommand)
        }
        WakeAndSTTManager.shared.onLiveDictationStart = { targetBox in
            JarvisOrchestrator.shared.startLiveDictation(targetBox: targetBox)
        }
        WakeAndSTTManager.shared.onLiveDictationDelta = { delta in
            JarvisOrchestrator.shared.appendLiveDictationDelta(delta)
        }
        WakeAndSTTManager.shared.onLiveDictationEnd = {
            JarvisOrchestrator.shared.finishLiveDictation()
        }
        WakeAndSTTManager.shared.onLiveScroll = { step in
            JarvisOrchestrator.shared.performLiveScroll(step)
        }
        WakeAndSTTManager.shared.onEmergencyStop = {
            JarvisOrchestrator.shared.emergencyStop(reason: "Voice STOP received.")
        }
        WakeAndSTTManager.shared.onSleepListening = {
            JarvisOrchestrator.shared.sleepListening()
        }
        WakeAndSTTManager.shared.onConfirmationDecision = { approved in
            SafetyGate.shared.resolveConfirmation(approved: approved)
        }
        WakeAndSTTManager.shared.onSmartDictationReady = { cleaned in
            JarvisOrchestrator.shared.handleSmartDictation(cleaned)
        }
        WakeAndSTTManager.shared.onListeningVoiceLevel = { level in
            VoiceMeterState.shared.update(level)
        }

        Self.wireHardwareCallbacks()
        InputInjector.shared.updateHotkeys(
            notch: state.notchBarHotkey,
            abort: state.abortHotkey,
            pushToTalk: state.pushToTalkTrigger
        )
        InputInjector.shared.startHardwareMonitor()
        SileroVADController.shared.setEnabled(state.useSileroVAD)
        SmartTurnController.shared.setEnabled(state.useSmartTurn)

        SpeakerVerifierController.shared.onStateChanged = {
            let verifier = SpeakerVerifierController.shared
            let appState = AppState.shared
            appState.isSpeakerModelInstalled = verifier.isModelInstalled
            appState.isSpeakerEnrolled = verifier.isEnrolled
            appState.isSpeakerDownloading = verifier.isDownloading
            appState.speakerStatusNote = verifier.statusNote
        }
        SpeakerVerifierController.shared.setEnabled(state.useSpeakerVerification)

        SpeechEnhancerController.shared.onStateChanged = {
            let enhancer = SpeechEnhancerController.shared
            let appState = AppState.shared
            appState.isEnhancerModelInstalled = enhancer.isModelInstalled
            appState.isEnhancerDownloading = enhancer.isDownloading
            appState.enhancerStatusNote = enhancer.statusNote
        }
        SpeechEnhancerController.shared.setEnabled(state.useSpeechEnhancement)

        OpenAIClient.shared.useFastMode = state.useOpenAIFastMode
        OpenAIClient.shared.useWebSocketMode = state.useOpenAIWebSocket

        Task {
            // Skips Speech Recognition prompt when Earlybird is on disk (.earlybird/.parakeet)
            // and starts listening once required audio permissions are granted.
            _ = await WakeAndSTTManager.shared.requestPermissions()
            state.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: false)
            state.permissions.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
            state.refreshMemoryUsage()
        }

        state.$speechState
            .combineLatest(state.$isScreenRecording, state.$screenRecordingCountdown, state.$liveStatusText)
            .combineLatest(GuideModeController.shared.$activeSteps)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshMenuBarAppearance() }
            .store(in: &cancellables)

        state.$phase
            .combineLatest(state.$isWakeListeningEnabled, state.$isSessionAwake, state.$activeWatcherSummary)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.refreshMenuBarAppearance()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .bensonOpenSettingsPopover)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.openSettingsFromExternal()
            }
            .store(in: &cancellables)

        // Run lightweight 2 FPS SCStream ring buffer while awake, dynamically boosting to 12 FPS strictly during `.acting` / settle,
        // plus opt-in C9 RAM-only System Audio Ear (purged immediately on sleep or toggle-off!).
        state.$isSessionAwake
            .combineLatest(state.$enablePrivacyShield, state.$excludedPrivacyApps)
            .combineLatest(state.$enableSystemAudioEar, state.$systemAudioBufferSeconds)
            .receive(on: RunLoop.main)
            .sink { combined, audioEar, audioSecs in
                let (isAwake, privacyOn, _) = combined
                if !audioEar {
                    ScreenVisionEngine.shared.purgeSystemAudioBuffer()
                }
                if isAwake {
                    let excluded = privacyOn ? AppState.shared.excludedAppNameSet() : Set<String>()
                    ScreenVisionEngine.shared.startLiveBuffer(
                        privacyShieldEnabled: privacyOn,
                        excludedAppNames: excluded,
                        captureSystemAudio: audioEar,
                        audioBufferSeconds: audioSecs
                    )
                } else {
                    ScreenVisionEngine.shared.stopLiveBuffer()
                }
            }
            .store(in: &cancellables)

        // C1: Live CoreML Silero VAD enable/disable toggle (graceful automatic fallback to local RMS VAD)
        state.$useSileroVAD
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SileroVADController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML Smart Turn v3.2 prosodic end-of-turn detector (off by default)
        state.$useSmartTurn
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SmartTurnController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML wespeaker_v2 speaker verification (macOS 15+, off by default)
        state.$useSpeakerVerification
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SpeakerVerifierController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML LocalVQE acoustic echo cancellation (macOS 14.2+, off by default)
        state.$useSpeechEnhancement
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SpeechEnhancerController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in OpenAI Responses API Fast Mode (service_tier: fast)
        state.$useOpenAIFastMode
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                OpenAIClient.shared.useFastMode = enabled
            }
            .store(in: &cancellables)

        // Opt-in OpenAI Responses API persistent WebSocket mode (off by default; auto-falls back to REST)
        state.$useOpenAIWebSocket
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                OpenAIClient.shared.useWebSocketMode = enabled
                if !enabled {
                    OpenAIClient.shared.resetWebSocketSession()
                }
            }
            .store(in: &cancellables)

        // C8 + C17b: Live configurable hotkeys & Push-to-Talk trigger
        state.$notchBarHotkey
            .combineLatest(state.$abortHotkey, state.$pushToTalkTrigger)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { notch, abort, ptt in
                InputInjector.shared.updateHotkeys(notch: notch, abort: abort, pushToTalk: ptt)
            }
            .store(in: &cancellables)

        state.$phase
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { phase in
                ScreenVisionEngine.shared.setActingHighFPS(phase == .acting)
                let isListening = (phase == .listening)
                WakeAndSTTManager.shared.setListeningMeterActive(isListening)
                if !isListening {
                    VoiceMeterState.shared.update(0)
                }
            }
            .store(in: &cancellables)

        // Auto-load local Parakeet Ultra onto Apple Neural Engine on wake (for Parakeet & Hybrid Earlybird modes)
        // and unload completely on 60s sleep (~45 MB idle RAM).
        state.$isSessionAwake
            .combineLatest(state.$sttMode)
            .receive(on: RunLoop.main)
            .sink { isAwake, mode in
                if isAwake && (mode == .parakeet || mode == .earlybird) {
                    ParakeetLocalSTT.shared.warmLoadIfInstalled()
                } else {
                    ParakeetLocalSTT.shared.unloadFromMemory()
                }
            }
            .store(in: &cancellables)

        // Live-switch Earlybird-29M streaming engine when user changes Transcription mode in Settings.
        state.$sttMode
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { mode in
                if !mode.usesEarlybirdTriggerWhenAvailable {
                    EarlybirdLocalSTT.shared.unloadFromMemory()
                }
                WakeAndSTTManager.shared.syncSTTMode()
            }
            .store(in: &cancellables)

        state.$parakeetModelChoice
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { choice in
                ParakeetLocalSTT.shared.selectModelChoice(choice)
            }
            .store(in: &cancellables)

        // Auto-clear HUD annotations when the user switches away from or quits the annotated app.
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                AppState.shared.handleWorkspaceAppChanged(activePID: pid)
            }
            .store(in: &cancellables)
        wsCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                AppState.shared.handleWorkspaceAppChanged(terminatedPID: pid)
            }
            .store(in: &cancellables)
    }

    private func updateSettingsFrame() {
        guard let window = settingsWindow, window.isVisible,
              let primaryHeight = NSScreen.screens.first?.frame.maxY else { return }
        let frame = window.frame
        let screenFrame = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        PopoverMetricsState.shared.setPopoverVisible(true, cgFrame: screenFrame)
    }

    public func windowDidMove(_ notification: Notification) {
        updateSettingsFrame()
    }

    public func windowDidResize(_ notification: Notification) {
        updateSettingsFrame()
    }

    /// Pure check for whether Benson is missing setup requirements.
    /// Localhost custom endpoints (e.g. Ollama, LM Studio, MLX) with a non-empty model ID do not require an API key.
    public nonisolated static func needsSetup(
        providerChoice: LLMProviderChoice,
        hasAnthropicKey: Bool,
        hasOpenAIKey: Bool,
        hasCustomKey: Bool,
        customBaseURL: String,
        customModelID: String,
        hasAccessibility: Bool,
        hasScreenRecording: Bool
    ) -> Bool {
        let hasLocalCustomEndpoint: Bool = {
            guard providerChoice == .custom,
                  !customModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let endpoint = CustomOpenAIClient.resolvedEndpointURL(from: customBaseURL) else {
                return false
            }
            return CustomOpenAIClient.isLocalEndpoint(endpoint)
        }()
        let hasConfiguredProvider = hasAnthropicKey || hasOpenAIKey || hasCustomKey || hasLocalCustomEndpoint
        return !hasConfiguredProvider || !hasAccessibility || !hasScreenRecording
    }

    public func windowWillClose(_ notification: Notification) {
        memTimer?.cancel()
        memTimer = nil
        PopoverMetricsState.shared.setPopoverVisible(false, cgFrame: nil)
        NotificationCenter.default.post(name: .bensonSettingsPopoverClosed, object: nil)
    }

    private nonisolated static func wireHardwareCallbacks() {
        InputInjector.shared.onDoubleEscapeAbort = {
            Task { @MainActor in
                NotchCommandBarController.shared.hide(restoreFocus: false)
                JarvisOrchestrator.shared.emergencyStop(reason: "Stopped via keyboard.")
            }
        }
        InputInjector.shared.onManualWakeHotkey = {
            Task { @MainActor in
                NotchCommandBarController.shared.toggle()
            }
        }
        InputInjector.shared.onHumanMouseOverride = {
            Task { @MainActor in
                JarvisOrchestrator.shared.emergencyStop(reason: "Paused — you moved the mouse.")
            }
        }
        InputInjector.shared.onCursorGlideFrame = { pt in
            Task { @MainActor in
                AppState.shared.moveAgentCursor(to: pt, clicked: false, autoHideAfter: 0.7)
            }
        }
        InputInjector.shared.onPushToTalkDown = {
            Task { @MainActor in
                WakeAndSTTManager.shared.beginPushToTalkCapture()
            }
        }
        InputInjector.shared.onPushToTalkUp = {
            Task { @MainActor in
                WakeAndSTTManager.shared.endPushToTalkCapture()
            }
        }
        InputInjector.shared.onUserClickObserved = { pt in
            Task { @MainActor in
                GuideModeController.shared.handleUserClick(at: pt)
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        false
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        let header = NSMenuItem(title: "Benson", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        let actions: [(String, Selector, String, String)] = [
            ("Command Bar", #selector(menuNotchBar), "", "command"),
            ("New Session", #selector(menuNewSession), "", "plus.bubble"),
            ("Stop Current Action", #selector(menuEmergencyStop), "", "stop.circle"),
            ("Open All Settings…", #selector(openSettings), ",", "gearshape"),
            ("Quit Benson", #selector(menuQuit), "q", "power")
        ]
        for (title, action, key, icon) in actions {
            if action == #selector(openSettings) { menu.addItem(.separator()) }
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            entry.target = self
            menu.addItem(entry)
        }
        item.menu = menu
        statusItem = item
        PopoverMetricsState.shared.onRequestCloseSettingsPopover = { [weak self] in
            self?.settingsWindow?.close()
            NSApp.deactivate()
        }
        PopoverMetricsState.shared.onRequestOpenSettingsPopover = { [weak self] in
            self?.openSettingsFromExternal()
        }
        refreshMenuBarAppearance()
    }

    public func openSettingsFromExternal() {
        showSettings(initialPage: "Model & Keys")
    }

    @objc func openSettings() {
        showSettings()
    }

    private func showSettings(initialPage: String? = nil) {
        let window: NSWindow
        if let settingsWindow {
            window = settingsWindow
            if let initialPage {
                window.contentViewController = NSHostingController(rootView: SettingsView(initialPage: initialPage))
            }
        } else {
            window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(initialPage: initialPage ?? "Voice")))
            window.title = "Benson Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.contentMinSize = NSSize(width: 670, height: 470)
            window.setContentSize(NSSize(width: 740, height: 550))
            if !window.setFrameUsingName("Benson Settings Window") {
                window.center()
            }
            window.setFrameAutosaveName("Benson Settings Window")
            window.isReleasedWhenClosed = false
            window.delegate = self
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        updateSettingsFrame()
        AppState.shared.refreshMemoryUsage()
        if memTimer == nil {
            memTimer = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled else { break }
                    AppState.shared.refreshMemoryUsage()
                }
            }
        }
    }

    private func refreshMenuBarAppearance() {
        guard let button = statusItem?.button else { return }
        let state = AppState.shared
        let symbolName: String
        switch state.phase {
        case .sleeping:
            if state.speechState != .idle {
                symbolName = "speaker.wave.2"
            } else if state.activeWatcherSummary != nil {
                symbolName = "eye.circle.fill"
            } else if !state.isWakeListeningEnabled {
                symbolName = "waveform.slash"
            } else {
                symbolName = state.isSessionAwake ? "waveform.circle.fill" : "waveform.circle"
            }
        case .listening: symbolName = "mic.circle.fill"
        case .thinking: symbolName = "sparkles"
        case .acting: symbolName = "cursorarrow.click.2"
        case .confirming: symbolName = "exclamationmark.triangle.fill"
        case .error: symbolName = "xmark.circle.fill"
        }
        let title = StatusPillController.resolvedStatusTitle(
            phase: state.phase, liveStatusText: state.liveStatusText,
            isScreenRecording: state.isScreenRecording, recordingCountdown: state.screenRecordingCountdown,
            isGuideActive: GuideModeController.shared.isActive,
            guideProgressLabel: GuideModeController.shared.stepProgressLabel, speech: state.speechState)
        let standby = state.isWakeListeningEnabled ? (state.isSessionAwake ? "Session awake" : "Standby") : "Wake word off"
        let status = state.phase == .sleeping && title == "Working" ? standby : title
        statusItem?.menu?.items.first?.title = "Benson  ·  " + status
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Benson") {
            img.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
        }
        button.title = " Benson"
        button.toolTip = state.activeWatcherSummary ?? status
    }

    @objc private func menuNotchBar() {
        NotchCommandBarController.shared.show()
    }

    @objc private func menuEmergencyStop() {
        JarvisOrchestrator.shared.emergencyStop()
    }

    @objc private func menuNewSession() {
        JarvisOrchestrator.shared.clearSession(showConfirmation: true)
    }

    @objc fileprivate func menuQuit() {
        quitApp()
    }

    private func quitApp() {
        memTimer?.cancel()
        memTimer = nil
        DarianTTSPlayer.shared.stop()
        LocalWatcherManager.shared.cancelAll(silent: true)
        GuideModeController.shared.stop(completed: false)
        SileroVADController.shared.unload()
        SmartTurnController.shared.setEnabled(false)
        SpeakerVerifierController.shared.setEnabled(false)
        SpeechEnhancerController.shared.setEnabled(false)
        OpenAIClient.shared.resetWebSocketSession()
        EarlybirdLocalSTT.shared.unloadFromMemory()
        ParakeetLocalSTT.shared.unloadFromMemory()
        WakeAndSTTManager.shared.setListeningMeterActive(false)
        VoiceMeterState.shared.update(0)
        WakeAndSTTManager.shared.stopListening()
        ScreenVisionEngine.shared.purgeSystemAudioBuffer()
        ScreenVisionEngine.shared.stopLiveBuffer()
        NotchCommandBarController.shared.hide(restoreFocus: false)
        StatusPillController.shared.hide()
        AppState.shared.flushLogsNow()
        if ScreenRecorderEngine.shared.isRecordingOrCountingDown {
            Task { @MainActor in
                await ScreenRecorderEngine.shared.stopRecording(silent: true)
                NSApplication.shared.terminate(nil)
            }
        } else {
            NSApplication.shared.terminate(nil)
        }
    }
}

public enum JarvisApp {
    @MainActor
    public static func main() {
        let app = NSApplication.shared
        let delegate = JarvisAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = makeMainMenu(delegate: delegate)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    @MainActor
    private static func makeMainMenu(delegate: JarvisAppDelegate) -> NSMenu {
        let mainMenu = NSMenu()
        let application = NSMenuItem()
        let applicationMenu = NSMenu(title: "Benson")
        let settings = NSMenuItem(title: "Settings…", action: #selector(JarvisAppDelegate.openSettings), keyEquivalent: ",")
        settings.target = delegate
        applicationMenu.addItem(settings)
        let quit = NSMenuItem(title: "Quit Benson", action: #selector(JarvisAppDelegate.menuQuit), keyEquivalent: "q")
        quit.target = delegate
        applicationMenu.addItem(quit)
        application.submenu = applicationMenu
        mainMenu.addItem(application)

        let edit = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        let editingActions: [(String, String, String)] = [
            ("Undo", "undo:", "z"),
            ("Redo", "redo:", "Z"),
            ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"),
            ("Select All", "selectAll:", "a")
        ]
        for (title, action, key) in editingActions {
            editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        edit.submenu = editMenu
        mainMenu.addItem(edit)
        return mainMenu
    }
}
