import SwiftUI
import WilcoCore
import WilcoTranscription

/// Whether to keep short audio clips of unclear lines, and how much space they use.
struct LearningSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppModel.keepClipsKey) private var keepClips = false
    @AppStorage(SettingsPage.storageKey) private var selectedPage = SettingsPage.audio.rawValue

    @State private var size: Int64 = 0
    @State private var confirmingDelete = false
    @State private var deleteFailed = false
    @State private var deleteRefused = false
    @State private var ultraSize: Int64?
    @State private var appleStatus: SpeechAssetStatus?
    @State private var whisperLargeSize: Int64?
    @State private var sortformerSize: Int64?

    private var installer: ModelInstaller { model.installer }

    var body: some View {
        Form {
            Section {
                Toggle("Keep audio clips to learn from shows", isOn: $keepClips)
                    .onChange(of: keepClips) { _, isOn in model.keepingClipsChanged(to: isOn) }
                SettingsFooter("Short clips of unclear lines and exchanges, saved beside each session.",
                               more: "They never leave this Mac. About 30–50 MB a show. Turned on during a capture, it keeps lines that start from then on; turned off, it stops at once and keeps what's saved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent("Using", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                Button("Delete All Clips", systemImage: "trash", role: .destructive) {
                    confirmingDelete = true
                }
                .disabled(model.isCapturing || size == 0)
                .help(model.isCapturing ? "Stop capture to delete clips" : "Delete every saved clip")
            }
            progressSection
            votersSection
        }
        .formStyle(.grouped)
        .onAppear {
            refreshSize()
            model.learning.refresh()
        }
        .task(id: installer.generation) {
            // Re-check now and then: macOS can add or remove its speech
            // models, and clips are written while a capture runs.
            while !Task.isCancelled {
                await refreshVoters()
                await refreshSizeInBackground()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog("Delete all clips?", isPresented: $confirmingDelete) {
            Button("Delete All Clips", role: .destructive) {
                Task {
                    do {
                        try await model.learning.deleteAllClips()
                    } catch is LearningController.CaptureIsRunning {
                        deleteRefused = true
                    } catch {
                        deleteFailed = true
                    }
                    refreshSize()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Labels made from them, and your answers in Check Clips, go too.")
        }
        .alert("Some clips couldn't be deleted", isPresented: $deleteFailed) {
            Button("OK") {}
        }
        .alert("Stop capture to delete clips", isPresented: $deleteRefused) {
            Button("OK") {}
        }
    }

    // MARK: Progress

    /// How far checking has got, and why it isn't running when it isn't.
    private var progressSection: some View {
        let progress = model.learning.progress
        return Section {
            if progress.total > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(progress.checked), total: Double(progress.total))
                        .accessibilityLabel("Clips checked")
                    HStack {
                        Text("\(progress.checked.formatted()) of \(progress.total.formatted()) clips checked")
                        Spacer()
                        Text("\(progress.finishedSessions) of \(progress.sessions.count) sessions finished")
                            .foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                }
            }
            Text(progressText)
                .foregroundStyle(.secondary)
        } header: {
            Text("Learning Progress")
        } footer: {
            SettingsFooter("Newest session first, in the background.",
                           more: "Other speech models listen to each clip and compare what they hear. It stops when capture starts and carries on 2 minutes after capture stops, as long as Wilco is open and the Mac is awake.")
        }
    }

    private var progressText: String {
        switch model.learning.state {
        case .noClips: "No clips yet. They are kept while capturing, when the switch above is on."
        case .needsVoters: "Can't check clips until at least two voters are installed."
        case .capturing: "Paused while capturing."
        case .waiting: "Starts 2 minutes after capture stops."
        case .starting: "Starting…"
        case .checking(let session):
            (["Checking the session from \(sessionName(session))"] + [model.learning.timeLeft].compactMap { $0 }).joined(separator: " · ")
        case .failed(let count):
            "\(count == 1 ? "1 session" : "\(count) sessions") couldn't be checked. Wilco tries again the next time it opens."
        case .allChecked(let date):
            date.map { "All clips checked. Finished \($0.formatted(.relative(presentation: .named)))." } ?? "All clips checked."
        }
    }

    private func sessionName(_ transcript: URL) -> String {
        SessionHistory.started(fromFileName: transcript)
            .map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? transcript.deletingPathExtension().lastPathComponent
    }

    // MARK: Voters

    /// The models that transcribe kept clips after a show, so their texts can
    /// be compared. Two must agree before a clip counts. They are downloaded
    /// in Speech Models; this shows how many are ready.
    private var votersSection: some View {
        Section {
            LabeledContent("Voters installed", value: "\(installedVoters) of 3")
            LabeledContent("Voice grouping", value: sortformerSize != nil ? "Installed" : "Not installed")
            Button("Speech Models…") { selectedPage = SettingsPage.speechModels.rawValue }
                .help("Download or remove the models learning uses")
        } header: {
            Text("Voters")
        } footer: {
            SettingsFooter("Labelling needs at least two.", more: "A channel's own engine doesn't vote on its clips.")
        }
    }

    private var installedVoters: Int {
        [ultraSize != nil, appleStatus == .installed, whisperLargeSize != nil]
            .filter { $0 }.count
    }

    private func refreshVoters() async {
        let ultra = installer.parakeetUltraStore
        let whisper = installer.whisperStore
        let sortformer = installer.sortformer
        let sizes = await Task.detached {
            (ultra.sizeOnDisk(), whisper.sizeOnDisk(of: .large), sortformer.sizeOnDisk())
        }.value
        ultraSize = sizes.0
        whisperLargeSize = sizes.1
        sortformerSize = sizes.2
        // Clips are labelled with the English model.
        appleStatus = await SpeechAssets.status(engine: .longForm, localeIdentifier: "en-US")
    }

    private func refreshSize() {
        size = ClipsFolder.totalSize(in: DataLocations.transcripts)
    }

    /// The same, with the folder walk off the main thread: it runs every few
    /// seconds while the pane is open, captures included, and a season of
    /// clips is thousands of files.
    private func refreshSizeInBackground() async {
        let transcripts = DataLocations.transcripts
        size = await Task.detached(priority: .utility) { ClipsFolder.totalSize(in: transcripts) }.value
    }
}
