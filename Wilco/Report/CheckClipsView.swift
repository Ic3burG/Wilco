import SwiftUI
import WilcoCore

/// The Review's offer to settle the clips the models disagreed on. Not a
/// finding: nothing went wrong, so it has no severity and can't be dismissed.
struct CheckClipsCard: View {
    @Environment(AppModel.self) private var app
    let clips: [ClipToCheck]
    let model: ReportModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(clips.count == 1
                    ? "1 clip the models couldn't settle, with a name in it."
                    : "\(clips.count) clips the models couldn't settle, with names in them.")
                    .font(.headline)
                let minutes = ClipCheck.minutes(for: clips)
                Text(minutes == 1 ? "About 1 minute." : "About \(minutes) minutes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Check Clips") { model.checkClips() }
                .disabled(app.isCapturing)
                .help(app.isCapturing ? "Stop capture to play clips" : "Listen to each clip and say what was said")
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
    }
}

/// Plays each clip and asks what was said. It works from the list as it was
/// when it opened, since every answer takes a clip off the Review's own list.
struct CheckClipsView: View {
    let checking: ReportModel.ClipsBeingChecked
    let model: ReportModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var check: ClipCheck
    @State private var isSaving = false
    @State private var problem: String?
    @State private var candidatesHeight: CGFloat = 0
    @FocusState private var focus: Focus?

    private static let cannotPlay = "This clip can't be played."

    private enum Focus { case clip, field, control }

    init(checking: ReportModel.ClipsBeingChecked, model: ReportModel) {
        self.checking = checking
        self.model = model
        _check = State(initialValue: ClipCheck(clips: checking.clips))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Check Clips").font(.headline)
                Spacer()
                if check.current != nil {
                    Text("\(check.index + 1) of \(check.clips.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if let clip = check.current {
                VStack(alignment: .leading, spacing: 14) {
                    place(of: clip)
                    playback(of: clip)
                    candidates(of: clip)
                    if check.wasNotSpeech {
                        Text("Answered: Not Speech").font(.callout).foregroundStyle(.secondary)
                    }
                    field
                }
                .disabled(isSaving)
            } else {
                Text("All done.")
                    .padding(.vertical, 8)
            }
            buttons
        }
        .padding(20)
        .frame(width: 520)
        // Out of the text field, so Space plays the clip.
        .defaultFocus($focus, .clip)
        // Until a save is over, nobody would see it fail.
        .interactiveDismissDisabled(isSaving)
        .onChange(of: app.clipPlayer.couldNotPlay) { _, failed in
            if failed { AccessibilityNotification.Announcement(Self.cannotPlay).post() }
        }
        .onDisappear { app.clipPlayer.stop() }
    }

    // MARK: The clip

    /// Whose line it is and when, as in the chat log.
    private func place(of clip: ClipToCheck) -> some View {
        let report = checking.report
        let line = report.message(for: clip)
        let channel = report.channels.first { $0.id == clip.channel }
        let date = line?.date ?? report.sessionStart.addingTimeInterval(clip.sessionOffset)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: channel?.name ?? "Unknown channel")
                .font(.callout.weight(.medium))
                .foregroundStyle((channel?.tint ?? .gray).color)
                .lineLimit(1)
            Text(report.clock.format(date, Date.FormatStyle(date: .omitted, time: .standard)))
                .fontWeight(.semibold)
                .monospacedDigit()
            Text(elapsedText(line?.elapsed ?? clip.sessionOffset))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .focusable()
        .focused($focus, equals: .clip)
        .focusEffectDisabled()
    }

    private func playback(of clip: ClipToCheck) -> some View {
        HStack(spacing: 12) {
            Button(app.clipPlayer.isPlaying ? "Stop" : "Play (\(clip.duration.formatted(.number.precision(.fractionLength(1)))) s)",
                   systemImage: app.clipPlayer.isPlaying ? "stop.fill" : "play.fill") { playOrStop(clip) }
                .keyboardShortcut("p", modifiers: .command)
                .focused($focus, equals: .control)
                .disabled(app.isCapturing)
                .help(app.isCapturing ? "Stop capture to play clips" : "Space, or ⌘P while typing")
                // Shortcuts come before typing, so Space is one only while
                // neither the field nor another control wants it.
                .background {
                    Button("Play or Stop") { playOrStop(clip) }
                        .keyboardShortcut(focus == nil || focus == .clip ? KeyboardShortcut(.space, modifiers: []) : nil)
                        .disabled(app.isCapturing)
                        .hidden()
                        .accessibilityHidden(true)
                }
            if app.clipPlayer.couldNotPlay {
                Text(verbatim: Self.cannotPlay).foregroundStyle(.orange)
            }
        }
    }

    private func playOrStop(_ clip: ClipToCheck) {
        if app.clipPlayer.isPlaying {
            app.clipPlayer.stop()
        } else {
            app.clipPlayer.play(clip.id, in: ClipsFolder.url(forTranscript: checking.transcript))
        }
    }

    /// What each model heard. Picking one fills the field.
    private func candidates(of clip: ClipToCheck) -> some View {
        ScrollView {
            Picker("What each model heard", selection: Binding(
                get: { clip.candidates.first { $0.text == check.draft }?.text },
                set: { if let text = $0 { check.draft = text } }
            )) {
                ForEach(clip.candidates, id: \.text) { candidate in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: candidate.text).fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: candidate.voter).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(candidate.voter): \(candidate.text)"))
                    .tag(String?.some(candidate.text))
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .focused($focus, equals: .control)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { candidatesHeight = $0 }
        }
        // Eight long ones would be taller than the screen.
        .frame(height: min(candidatesHeight, 300))
        .scrollBounceBehavior(.basedOnSize)
        // Each clip's list starts at its top.
        .id(clip.id)
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("What was said", text: $check.draft, prompt: Text("What was said"), axis: .vertical)
                .labelsHidden()
                // Hiding the label takes it from VoiceOver too.
                .accessibilityLabel("What was said")
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...6)
                .focused($focus, equals: .field)
                .onSubmit { save(check.answer()) }
                // Escape in the field becomes a cancel that the sheet would
                // close on, and never reaches the button below.
                .onExitCommand(perform: escape)
            Text("Write what was said. Keep capitals on names.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Moving on

    private var buttons: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let problem {
                Text(verbatim: problem)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Back") { move { check.back() } }
                    .disabled(!check.canGoBack || isSaving)
                    .focused($focus, equals: .control)
                if let clip = check.current {
                    Button("Skip") { move { check.skip() } }
                        .disabled(isSaving)
                        .focused($focus, equals: .control)
                    Button("Not Speech") { save(ClipAnswer(clip: clip.id, text: nil)) }
                        .disabled(isSaving)
                        .focused($focus, equals: .control)
                        .help("Nobody is talking in this clip")
                }
                Spacer()
                Button("Done") { dismiss() }
                    .disabled(isSaving)
                    // Escape outside the field. It isn't quite Done, so it
                    // has a button of its own.
                    .background {
                        Button("Leave", action: escape)
                            .keyboardShortcut(.cancelAction)
                            .disabled(isSaving)
                            .hidden()
                            .accessibilityHidden(true)
                    }
                    .focused($focus, equals: .control)
                if check.current != nil {
                    Button("Save") { save(check.answer()) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!check.canSave || isSaving)
                        .focused($focus, equals: .control)
                }
            }
        }
    }

    /// The first Escape while typing only leaves the field, so a stray press
    /// can't lose what was typed.
    private func escape() {
        guard !isSaving else { return }
        if focus == .field, check.hasUnsavedTyping {
            focus = .clip
        } else {
            dismiss()
        }
    }

    /// Moves on only once the answer is on disk.
    private func save(_ answer: ClipAnswer?) {
        // Return can reach both the field and the Save button.
        guard let answer, !isSaving else { return }
        isSaving = true
        problem = nil
        Task {
            do {
                try await model.record(answer, for: checking.transcript)
                isSaving = false
                move { check.saved(answer) }
            } catch {
                isSaving = false
                failed(error.localizedDescription)
            }
        }
    }

    private func failed(_ reason: String) {
        // The window can still close, or the session change, during a save.
        guard model.clipsBeingChecked?.id == checking.id else {
            app.lastMessage = "Check Clips couldn't save your last answer: \(reason)"
            return
        }
        let message = "Couldn't save: \(reason)"
        problem = message
        // Saving turned the field off, which took the focus. Escape looks
        // after typing only from there.
        focus = check.hasUnsavedTyping ? .field : .clip
        AccessibilityNotification.Announcement(message).post()
    }

    private func move(_ change: () -> Void) {
        app.clipPlayer.stop()
        problem = nil
        change()
        focus = .clip
    }
}
