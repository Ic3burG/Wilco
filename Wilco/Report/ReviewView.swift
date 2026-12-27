import SwiftUI
import WilcoCore

/// What went wrong in a session, with one-click fixes to the open show.
struct ReviewView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: ReportModel
    @State private var showDismissed = false

    var body: some View {
        content
            // Labels arrive hours after the show, perhaps with this open.
            .onChange(of: app.learning.progress.finishedSessions, initial: true) { _, finished in
                model.labelsChanged(finishedSessions: finished)
            }
            // Here rather than on the card, which goes once every clip is answered.
            .sheet(item: $model.clipsBeingChecked) { CheckClipsView(checking: $0, model: model) }
            // The window closed, or another session was chosen.
            .onDisappear {
                model.clipsBeingChecked = nil
                app.clipPlayer.stop()
            }
    }

    @ViewBuilder private var content: some View {
        if let review = model.review {
            let visible = review.findings.filter { !model.dismissed.contains(model.dismissKey($0)) }
            let hidden = review.findings.filter { model.dismissed.contains(model.dismissKey($0)) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(summary(review, findings: visible.count))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let clips = model.selection.flatMap({ app.learning.progress.session(for: $0) }), !clips.finished {
                        Label("\(clips.checked) of \(clips.total) clips checked. Names and accuracy may change.",
                              systemImage: "waveform.badge.magnifyingglass")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .help("Settings › Learning shows how long is left")
                    }
                    if app.isCapturing {
                        Label("Fixes are off while capturing: changing the show restarts transcription on the channels it touches.",
                              systemImage: "record.circle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    if visible.isEmpty {
                        Text(review.findings.isEmpty ? "Nothing to flag in this session." : "Every finding is dismissed.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    }
                    ForEach(visible) { finding in
                        FindingCard(finding: finding, review: review, model: model)
                    }
                    if !hidden.isEmpty {
                        HStack {
                            Button(showDismissed ? "Hide \(hidden.count) dismissed" : "Show \(hidden.count) dismissed") {
                                showDismissed.toggle()
                            }
                            if showDismissed {
                                Button("Restore all") { model.restoreDismissed(hidden) }
                            }
                        }
                        .buttonStyle(.link)
                        if showDismissed {
                            ForEach(hidden) { finding in
                                FindingCard(finding: finding, review: review, model: model).opacity(0.6)
                            }
                        }
                    }
                    if !review.clipsToCheck.isEmpty {
                        CheckClipsCard(clips: review.clipsToCheck, model: model)
                    }
                    SectionTitle(text: "This show over time").padding(.top, 14)
                    TrendTable(review: review, loading: model.history == nil)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 820, alignment: .leading)
            }
        } else {
            ProgressView("Reviewing…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func summary(_ review: ShowReview, findings: Int) -> String {
        var parts = [elapsedText(review.stats.duration), "\(review.stats.lines.formatted()) lines",
                     findings == 1 ? "1 finding" : "\(findings) findings"]
        if let p90 = review.stats.delayP90 {
            parts.append("9 in 10 lines appeared within \(p90.formatted(.number.precision(.fractionLength(1)))) s")
        }
        return parts.joined(separator: " · ")
    }
}

private struct FindingCard: View {
    let finding: Finding
    let review: ShowReview
    @Bindable var model: ReportModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .padding(.top, 6)
                .accessibilityLabel(severityName)
            VStack(alignment: .leading, spacing: 6) {
                Text(finding.title).font(.headline)
                Text(finding.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if finding.id == "vocabulary" {
                    VocabularyPicker(review: review, model: model)
                }
                HStack(spacing: 8) {
                    if finding.id != "vocabulary" {
                        ForEach(finding.fixes, id: \.self) { FixButton(fix: $0.fix, label: $0.label, review: review, model: model) }
                    }
                    if !finding.evidence.isEmpty {
                        Button("Show lines") { model.showLines(finding) }
                    }
                    Button("Dismiss") { model.dismiss(finding) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
    }

    private var color: Color {
        switch finding.severity {
        case .problem: .red
        case .warning: .orange
        case .info: .blue
        }
    }

    private var severityName: String {
        switch finding.severity {
        case .problem: "Problem"
        case .warning: "Warning"
        case .info: "Note"
        }
    }
}

/// A fix as a button: done, unavailable for this show, or ready.
private struct FixButton: View {
    @Environment(AppModel.self) private var app
    let fix: ShowFix
    let label: String
    let review: ShowReview
    @Bindable var model: ReportModel
    /// For a fix-up: whether the open show can take it. Its rules may have
    /// changed since the session.
    @State private var check: FixUpCheck?

    var body: some View {
        button
            .task(id: CheckInput(fix, show: app.document)) {
                guard case .addFixUp(let fixUp) = fix else { return }
                let checked = await app.document.checkAdding(fixUp)
                if !Task.isCancelled { check = checked }
            }
    }

    /// What the check reads, so it runs again only when that changes.
    private struct CheckInput: Equatable {
        let fix: ShowFix
        let context: FixUpContext?

        init(_ fix: ShowFix, show: ShowDocument) {
            self.fix = fix
            if case .addFixUp = fix { context = FixUpContext(show) } else { context = nil }
        }
    }

    @ViewBuilder private var button: some View {
        if app.document.isApplied(fix) && review.applies(to: app.document) {
            Label("Done", systemImage: "checkmark")
                .font(.callout)
                .foregroundStyle(.green)
                .help(label)
        } else if app.isCapturing {
            Button(label) {}
                .disabled(true)
                .help("Stop capture to apply fixes")
        } else if let whyUnavailable {
            Button(label) {}
                .disabled(true)
                .help(whyUnavailable)
        } else {
            Button(label) {
                // The show may have changed since this was drawn.
                guard whyUnavailable == nil else { return }
                app.document = app.document.applying(fix)
                model.show = app.document
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var whyUnavailable: String? {
        let otherShow = "Open the show this session was recorded with"
        guard review.applies(to: app.document) else { return otherShow }
        if case .addFixUp(let fixUp) = fix {
            guard let check, check.isCurrent(for: fixUp, in: app.document) else { return "Checking the open show’s rules…" }
            return check.obstacle?.message
        }
        return app.document.canApply(fix) ? nil : otherShow
    }
}

/// Ticks for each suggested word; names known to have been heard wrong start ticked.
private struct VocabularyPicker: View {
    @Environment(AppModel.self) private var app
    let review: ShowReview
    @Bindable var model: ReportModel
    @State private var chosen: Set<String> = []
    @State private var chosenFor: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(review.suggestions, id: \.term) { suggestion in
                let known = app.document.isApplied(.addVocabulary([suggestion.term]))
                Toggle(isOn: Binding(
                    get: { known || chosen.contains(suggestion.term) },
                    set: { if $0 { chosen.insert(suggestion.term) } else { chosen.remove(suggestion.term) } }
                )) {
                    HStack(spacing: 6) {
                        Text(suggestion.term).font(.callout.weight(.medium))
                        Text(caption(suggestion)).font(.callout).foregroundStyle(.secondary)
                        if known { Text("in vocabulary").font(.caption).foregroundStyle(.green) }
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(known)
            }
            let fix = ShowFix.addVocabulary(review.suggestions.map(\.term).filter { chosen.contains($0) })
            Button(chosen.count == 1 ? "Add 1 to vocabulary" : "Add \(chosen.count) to vocabulary") {
                app.document = app.document.applying(fix)
                model.show = app.document
                chosen = []
            }
            .buttonStyle(.borderedProminent)
            .disabled(chosen.isEmpty || app.document.isApplied(fix) || !review.applies(to: app.document) || app.isCapturing)
            .help(app.isCapturing ? "Stop capture to apply fixes"
                  : review.applies(to: app.document) ? "" : "Open the show this session was recorded with")
            .padding(.top, 4)
        }
        .onAppear(perform: resetChoice)
        .onChange(of: review.suggestions.map(\.term)) { resetChoice() }
    }

    private func caption(_ suggestion: VocabularySuggestion) -> String {
        if suggestion.fromClips {
            let clips = "wrong in \(suggestion.count) checked clips"
            return suggestion.heardAs.map { "\(clips), for example “\($0)”" } ?? clips
        }
        if let heard = suggestion.heardAs { return "heard as “\(heard)” ×\(suggestion.count)" }
        return "×\(suggestion.count)"
    }

    private func resetChoice() {
        let terms = review.suggestions.map(\.term)
        guard terms != chosenFor else { return }
        chosenFor = terms
        chosen = Set(review.suggestions.filter(\.isMisheard).map(\.term))
            .filter { !app.document.isApplied(.addVocabulary([$0])) }
    }
}

/// This session beside up to four earlier sessions of the same show.
private struct TrendTable: View {
    let review: ShowReview
    let loading: Bool

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow {
                ForEach(["Session", "Lines", "Fillers", "Unclear", "Delay (90%)", "Hard-line errors"], id: \.self) {
                    Text($0).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            row("This session", lines: review.stats.lines, fillers: review.stats.fillerShare,
                unclear: review.stats.unclearShare, delay: review.stats.delayP90,
                hardLineErrors: review.clipErrorRate)
                .fontWeight(.semibold)
            ForEach(review.trend) { past in
                row(CaptureClock(capture: past.timeZone, at: past.started)
                        .format(past.started, .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()),
                    lines: past.lines, fillers: past.fillerShare, unclear: past.unclearShare, delay: past.delayP90,
                    hardLineErrors: past.clipErrorRate)
            }
        }
        .font(.callout)
        .monospacedDigit()
        if loading {
            ProgressView("Reading earlier sessions…").controlSize(.small)
        } else if review.trend.isEmpty {
            Text("No earlier sessions of this show yet.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func row(_ name: String, lines: Int, fillers: Double, unclear: Double, delay: Double?, hardLineErrors: Double?) -> some View {
        GridRow {
            Text(name)
            Text(lines.formatted())
            Text(fillers.formatted(.percent.precision(.fractionLength(0))))
            Text(unclear.formatted(.percent.precision(.fractionLength(1))))
            Text(delay.map { "\($0.formatted(.number.precision(.fractionLength(1)))) s" } ?? "—")
            Text(hardLineErrors.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
        }
    }
}
