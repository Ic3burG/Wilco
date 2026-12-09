import SwiftUI
import WilcoCore

/// The welcome map: a drawing of Wilco's window on the left, one page per
/// area on the right. It opens as Wilco does until "Don't show this again on
/// launch" is ticked here or the setting is turned off in General.
struct WelcomeMapView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsPage.storageKey) private var selectedSettingsPage = SettingsPage.audio.rawValue
    @AppStorage(WelcomeMap.showsOnLaunchKey) private var showsOnLaunch = WelcomeMap.showsOnLaunchDefault
    @State private var index = 0

    private var page: WelcomeMap.Page { WelcomeMap.pages[index] }
    private var isLast: Bool { index == WelcomeMap.pages.count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Welcome to Wilco").font(.title2.bold())
                Text("Where everything is, and what to do before show day.")
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 20) {
                MapDrawing(current: page.block) { index = WelcomeMap.pageIndex(for: $0) }
                    .frame(width: 330)
                PageView(page: page, count: WelcomeMap.pages.count)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            HStack {
                // Shortcuts on buttons work whatever has keyboard focus.
                Toggle("Don't show this again on launch", isOn: Binding(
                    get: { !showsOnLaunch }, set: { showsOnLaunch = !$0 }
                ))
                .toggleStyle(.checkbox)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("User Guide") { Guide.userGuide.open(anchor: page.guideAnchor) }
                if let settings = page.settingsPage {
                    Button("Open \(settings.title)") {
                        selectedSettingsPage = settings.rawValue
                        dismiss()
                        openSettings()
                    }
                }
                Button("Back") { index -= 1 }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(index == 0)
                Button(isLast ? "Done" : "Next") {
                    if isLast { dismiss() } else { index += 1 }
                }
                .keyboardShortcut(.defaultAction)
            }
            // → as a button shortcut too, kept out of the layout.
            .background {
                Button("Next Page") { if !isLast { index += 1 } }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
        .padding(20)
        .frame(width: 720, height: 420)
    }
}

/// Help › Welcome to Wilco, and Settings › General › Show Welcome Map….
/// Brings the main window back first, so the map has somewhere to appear
/// when that window was closed or behind Settings.
struct WelcomeMapCommand: View {
    let model: AppModel
    var title = "Welcome to Wilco"
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) {
            openWindow(id: "main")
            model.showsWelcomeMap = true
        }
    }
}

private struct PageView: View {
    let page: WelcomeMap.Page
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(i <= page.id ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: i == page.id ? 16 : 8, height: 4)
                }
                Text("\(page.id + 1) of \(count)")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(page.id + 1) of \(count)")
            Text(page.title).font(.headline)
            Text(page.summary).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(page.bullets, id: \.self) { bullet in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.secondary)
                        Text(bullet).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 2)
        }
    }
}

/// Wilco's window drawn as labelled boxes. The current page's area is filled.
private struct MapDrawing: View {
    let current: WelcomeMap.Block?
    let select: (WelcomeMap.Block) -> Void

    var body: some View {
        VStack(spacing: 4) {
            box(.toolbar, "Toolbar: Start · Report · Configurations")
                .frame(height: 26)
            HStack(spacing: 4) {
                box(.sidebar, "Device ▾\nSidebar").frame(width: 76)
                box(.transcript, "Transcript\nMatrix")
                box(.inspector, "Inspector").frame(width: 84)
            }
            .frame(height: 150)
            box(.toolbar, "Status bar").frame(height: 22)
            Text("Settings")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            HStack(spacing: 4) {
                box(.speechModels, "Speech Models")
                box(.rules, "Rules · Destinations")
            }
            .frame(height: 40)
        }
    }

    private func box(_ block: WelcomeMap.Block, _ label: String) -> some View {
        let on = block == current
        let number = WelcomeMap.pageIndex(for: block) + 1
        return Button { select(block) } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(on ? Color.accentColor : Color.secondary.opacity(0.08))
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(on ? Color.accentColor : Color.secondary.opacity(0.35))
                Text(label)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(on ? Color.white : Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(4)
                Text("\(number)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(on ? Color.white : Color.secondary)
                    .padding(4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label.replacingOccurrences(of: "\n", with: " ")), page \(number)")
    }
}
