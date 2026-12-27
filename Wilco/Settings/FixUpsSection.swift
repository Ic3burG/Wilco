import SwiftUI
import WilcoCore

/// The show's fix-ups: names the speech model keeps getting wrong and what to
/// write instead. A pair isn't edited in place; remove it and add it again.
struct FixUpsSection: View {
    @Environment(AppModel.self) private var model
    /// Phrases each fix-up stops rules hearing. Worked out when the fix-ups or
    /// the rules change, not as rows are drawn.
    @State private var silenced: [FixUp.ID: [String]] = [:]

    var body: some View {
        Section {
            ForEach(model.document.fixUps) { fixUp in
                FixUpRow(fixUp: fixUp, warning: fixUp.isEnabled ? FixUp.silencedWarning(silenced[fixUp.id] ?? []) : nil)
            }
            AddFixUpRow()
        } header: {
            Text("Fix-ups")
        } footer: {
            SettingsFooter("Applied to every channel, before rules. Changes start with the next line.", more: "When Wilco hears the words on the left, it writes the words on the right. Rules and highlights hear the corrected line, so check them after adding a fix-up. Try the vocabulary first; fix-ups are for names that are still misheard.")
        }
        .task(id: SilencedCheck(model.document, fixUps: model.document.fixUps)) {
            let show = model.document
            let found = await show.phrasesSilenced(byEach: show.fixUps)
            if !Task.isCancelled { silenced = found }
        }
    }
}

/// What decides which phrases are silenced, so the check runs again only when
/// one of them changes.
private struct SilencedCheck: Equatable {
    let fixUps: [FixUp]
    let rules: [AutomationRule]
    let highlights: [HighlightRule]

    init(_ show: ShowDocument, fixUps: [FixUp]) {
        self.fixUps = fixUps
        rules = show.rules
        highlights = show.highlights
    }
}

/// One fix-up: a switch, both texts and Remove. Texts come from the show, so
/// they are shown verbatim.
private struct FixUpRow: View {
    @Environment(AppModel.self) private var model
    let fixUp: FixUp
    let warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(isOn: isEnabled) { Text(verbatim: "Fix-up: \(pair)") }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: fixUp.find)
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.secondary)
                    Text(verbatim: fixUp.replacement)
                }
                .foregroundStyle(fixUp.isEnabled ? .primary : .secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: pair))
                Spacer()
                Button("Remove") { model.document.fixUps.removeAll { $0.id == fixUp.id } }
                    .accessibilityLabel(Text(verbatim: "Remove fix-up: \(pair)"))
            }
            if let warning { SilencedWarning(text: warning) }
        }
    }

    private var pair: String { "heard \(fixUp.find), write \(fixUp.replacement)" }

    private var isEnabled: Binding<Bool> {
        Binding(
            get: { fixUp.isEnabled },
            set: { value in
                guard let index = model.document.fixUps.firstIndex(where: { $0.id == fixUp.id }) else { return }
                model.document.fixUps[index].isEnabled = value
            }
        )
    }
}

/// Two fields and Add. Its own view, so typing doesn't redraw the list.
private struct AddFixUpRow: View {
    @Environment(AppModel.self) private var model
    @State private var find = ""
    @State private var replacement = ""
    @State private var warning: String?
    @FocusState private var findIsFocused: Bool

    var body: some View {
        let refusal = FixUp.refusal(find: find, replacement: replacement, in: model.document.fixUps)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField("Heard", text: $find, prompt: Text("Heard"))
                    .focused($findIsFocused)
                    .onSubmit(add)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Write", text: $replacement, prompt: Text("Write"))
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(refusal != nil)
                    .accessibilityLabel("Add fix-up")
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            if let message = refusal?.message {
                Text(verbatim: message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if refusal == nil, let warning { SilencedWarning(text: warning) }
        }
        .task(id: SilencedCheck(model.document, fixUps: draft)) {
            guard let fixUp = draft.first else {
                warning = nil
                return
            }
            // Waits for a pause in the typing, so checks don't pile up.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await model.document.phrasesSilenced(byEach: [fixUp])
            if !Task.isCancelled { warning = FixUp.silencedWarning(found[fixUp.id] ?? []) }
        }
    }

    /// The typed pair when it could be added, else nothing.
    private var draft: [FixUp] {
        guard let added = FixUp.adding(find: find, replacement: replacement, to: model.document.fixUps)?.last else { return [] }
        // One ID for every draft, so the same text is the same draft.
        return [FixUp(id: Self.draftID, find: added.find, replacement: added.replacement)]
    }

    private static let draftID = UUID()

    private func add() {
        guard let list = FixUp.adding(find: find, replacement: replacement, to: model.document.fixUps) else { return }
        model.document.fixUps = list
        find = ""
        replacement = ""
        findIsFocused = true
    }
}

private struct SilencedWarning: View {
    let text: String

    var body: some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}
