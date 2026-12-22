import SwiftUI

/// Every model Benson can download, with its status, size on disk and a download or delete button.
struct LocalModelsSettingsPage: View {
    @ObservedObject var appState: AppState

    @State private var sizes: [LocalModelKind: Int64] = [:]
    @State private var pendingDelete: LocalModelKind?
    @State private var refreshToken = 0

    let speaker: () -> Void
    let enhancer: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(parakeetRows + [.silero, .smartTurn, .voiceID, .echoCancellation]) { kind in
                modelRow(kind)
            }
            Text("Downloaded models use " + LocalModelDisk.formatted(totalDownloaded) + ". Select a voice pack under Voice to download it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: sizeKey) {
            await refreshSizes()
        }
        .confirmationDialog(
            pendingDelete.map { "Delete \($0.name)?" } ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { kind in
            Button("Delete", role: .destructive) { delete(kind) }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { kind in
            Text("This frees \(LocalModelDisk.formatted(sizes[kind] ?? 0)). You can download it again at any time.")
        }
    }

    // MARK: - Rows

    /// The active voice pack always, the other one only while it is still on disk.
    private var parakeetRows: [LocalModelKind] {
        [LocalModelKind.parakeetV2, .parakeetUltra].filter { kind in
            kind.parakeetChoice == appState.parakeetModelChoice || (sizes[kind] ?? 0) > 0
        }
    }

    private struct RowState {
        var installed: Bool
        var downloading: Bool
        var progress: Double?
        var unsupportedNote: String?
        var inUse: Bool
        var note: String?
    }

    private func state(for kind: LocalModelKind) -> RowState {
        switch kind {
        case .parakeetV2, .parakeetUltra:
            let isActive = kind.parakeetChoice == appState.parakeetModelChoice
            let usesParakeet = appState.sttMode == .earlybird || appState.sttMode == .parakeet
            return RowState(
                installed: isActive ? appState.isParakeetInstalled : (sizes[kind] ?? 0) > 0,
                downloading: isActive && appState.isParakeetDownloading,
                progress: nil,
                unsupportedNote: nil,
                inUse: isActive && usesParakeet,
                note: isActive && !appState.isParakeetInstalled && !appState.parakeetStatusNote.isEmpty ? appState.parakeetStatusNote : nil
            )
        case .silero:
            return RowState(
                installed: appState.isSileroVADInstalled,
                downloading: appState.isSileroVADDownloading,
                progress: nil,
                unsupportedNote: nil,
                inUse: appState.useSileroVAD,
                note: nil
            )
        case .smartTurn:
            return RowState(
                installed: appState.isSmartTurnInstalled,
                downloading: appState.isSmartTurnDownloading,
                progress: nil,
                unsupportedNote: nil,
                inUse: appState.useSmartTurn,
                note: appState.smartTurnStatusNote.hasPrefix("Download failed") ? appState.smartTurnStatusNote : nil
            )
        case .voiceID:
            return RowState(
                installed: appState.isSpeakerModelInstalled,
                downloading: appState.isSpeakerDownloading,
                progress: nil,
                unsupportedNote: SpeakerVerifierController.isSupportedOnThisOS ? nil : "Needs macOS 15 or later.",
                inUse: appState.useSpeakerVerification,
                note: nil
            )
        case .echoCancellation:
            return RowState(
                installed: appState.isEnhancerModelInstalled,
                downloading: appState.isEnhancerDownloading,
                progress: nil,
                unsupportedNote: SystemAudioLoopback.isSupported ? nil : "Needs macOS 14.2 or later.",
                inUse: appState.useSpeechEnhancement,
                note: nil
            )
        }
    }

    private func statusLine(_ kind: LocalModelKind, _ row: RowState) -> String {
        if let unsupported = row.unsupportedNote { return unsupported }
        if row.downloading {
            if let progress = row.progress {
                return "Downloading, \(Int((progress * 100).rounded()))%…"
            }
            return "Downloading…"
        }
        if row.installed {
            let size = sizes[kind] ?? 0
            return size > 0 ? "On this Mac, \(LocalModelDisk.formatted(size))." : "On this Mac."
        }
        return "Not downloaded (\(kind.approximateDownload))."
    }

    private func modelRow(_ kind: LocalModelKind) -> some View {
        let row = state(for: kind)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(kind.name).fontWeight(.medium)
                Text(kind.purpose + " " + statusLine(kind, row) + (row.inUse && row.installed ? " In use." : ""))
                    .font(.caption).foregroundStyle(.secondary)
                if let note = row.note { Text(note).font(.caption).foregroundStyle(.orange) }
                if row.downloading, let progress = row.progress { ProgressView(value: progress) }
            }
            Spacer()
            trailingControl(kind, row)
        }
    }

    @ViewBuilder
    private func trailingControl(_ kind: LocalModelKind, _ row: RowState) -> some View {
        if row.unsupportedNote != nil {
            EmptyView()
        } else if row.downloading {
            if row.progress == nil {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Downloading \(kind.name)")
            }
        } else if row.installed {
            Button("Delete…", role: .destructive) {
                pendingDelete = kind
            }
            .accessibilityLabel("Delete \(kind.name)")
        } else if let action = downloadAction(kind) {
            Button("Download", action: action)
                .accessibilityLabel("Download \(kind.name)")
        }
    }

    // MARK: - Actions

    /// The same download each feature's own switch offers. Only the active voice pack downloads here.
    private func downloadAction(_ kind: LocalModelKind) -> (() -> Void)? {
        switch kind {
        case .parakeetV2, .parakeetUltra:
            guard kind.parakeetChoice == appState.parakeetModelChoice else { return nil }
            return { ParakeetLocalSTT.shared.downloadModel() }
        case .silero:
            return { SileroVADController.shared.downloadAndLoad() }
        case .smartTurn:
            return { SmartTurnController.shared.downloadAndLoad() }
        case .voiceID:
            return { speaker() }
        case .echoCancellation:
            return { enhancer() }
        }
    }

    private func delete(_ kind: LocalModelKind) {
        pendingDelete = nil
        switch kind {
        case .parakeetV2, .parakeetUltra:
            if let choice = kind.parakeetChoice {
                ParakeetLocalSTT.shared.removeModel(choice)
            }
        case .silero:
            SileroVADController.shared.removeCachedModel()
        case .smartTurn:
            SmartTurnController.shared.removeCachedModel()
        case .voiceID:
            SpeakerVerifierController.shared.removeCachedModel()
        case .echoCancellation:
            SpeechEnhancerController.shared.removeCachedModel()
        }
        Task { @MainActor in
            // Deletion and the state updates it triggers finish on the next turns of the run loop.
            try? await Task.sleep(nanoseconds: 400_000_000)
            refreshToken &+= 1
        }
    }

    // MARK: - Sizes

    /// Changes whenever a model may have appeared or disappeared on disk.
    private var sizeKey: String {
        [
            appState.isParakeetInstalled, appState.isParakeetDownloading,
            appState.isSileroVADInstalled, appState.isSmartTurnInstalled,
            appState.isSpeakerModelInstalled, appState.isEnhancerModelInstalled
        ].map { $0 ? "1" : "0" }.joined() + "\(appState.parakeetModelChoice.rawValue)-\(refreshToken)"
    }

    private var totalDownloaded: Int64 {
        sizes.values.reduce(0, +)
    }

    private func refreshSizes() async {
        let locations = LocalModelKind.allCases.map { ($0, $0.location) }
        let measured = await Task.detached(priority: .utility) { () -> [LocalModelKind: Int64] in
            var result: [LocalModelKind: Int64] = [:]
            for (kind, url) in locations {
                result[kind] = LocalModelDisk.sizeOnDisk(at: url)
            }
            return result
        }.value
        sizes = measured
    }
}
