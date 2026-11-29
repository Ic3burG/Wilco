import SwiftUI
import WilcoCore

/// Capture state along the bottom of the window: one entry per device in use.
struct CaptureStatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            if model.deviceHealth.isEmpty {
                StateLabel(state: model.isCapturing ? .starting : .stopped, text: nil)
            } else {
                ForEach(devices, id: \.key) { key, health in
                    DeviceStatus(health: health, fallbackName: key.isEmpty ? "System Default Input" : key)
                }
            }
            if reconnects > 0 {
                Label("\(reconnects)", systemImage: "arrow.triangle.2.circlepath")
                    .help("Times an audio device was rebuilt after dropping out")
            }
            if dropped > 0 {
                Label("\(dropped)", systemImage: "exclamationmark.triangle")
                    .help("Audio frames discarded because transcription fell behind")
            }
            if model.sharing.isOn {
                SharingStatus(sharing: model.sharing)
            } else if model.sharing.stoppedUnexpectedly {
                SharingStoppedStatus(sharing: model.sharing)
            }
            Spacer()
            CaptureButton()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var devices: [(key: String, value: CaptureHealth)] {
        model.deviceHealth.sorted { ($0.value.deviceName, $0.key) < ($1.value.deviceName, $1.key) }
    }

    private var reconnects: Int { model.deviceHealth.values.reduce(0) { $0 + $1.recoveryCount } }
    private var dropped: Int { model.deviceHealth.values.reduce(0) { $0 + $1.droppedFrames } }
}

/// Shown only while sharing is on, so the operator can't forget it is.
/// Clicking it opens Settings › Sharing.
private struct SharingStatus: View {
    let sharing: SharingController
    @AppStorage(SettingsPage.storageKey) private var selectedPage = SettingsPage.audio.rawValue
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let count = sharing.connectedViewers
        Button {
            selectedPage = SettingsPage.sharing.rawValue
            openSettings()
        } label: {
            Label(sharing.isReconnecting ? "Sharing · reconnecting" : "Sharing · \(count) \(count == 1 ? "viewer" : "viewers")",
                  systemImage: "dot.radiowaves.left.and.right")
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(sharing.isReconnecting
            ? "The network dropped; waiting for it to come back. Click to open Settings › Sharing."
            : sharing.isStarting
            ? "Starting the browser viewer. Click to open Settings › Sharing."
            : "Browsers connected to the live transcript. Click to open Settings › Sharing.")
    }
}

/// Shown after sharing stopped without the operator asking, until clicked.
/// Clicking opens Settings › Sharing, which says why.
private struct SharingStoppedStatus: View {
    let sharing: SharingController
    @AppStorage(SettingsPage.storageKey) private var selectedPage = SettingsPage.audio.rawValue
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            sharing.acknowledgeStopped()
            selectedPage = SettingsPage.sharing.rawValue
            openSettings()
        } label: {
            Label("Sharing stopped", systemImage: "exclamationmark.triangle.fill")
                .lineLimit(1)
                .foregroundStyle(.orange)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Browsers can't see the transcript any more. Click to open Settings › Sharing.")
    }
}

private struct DeviceStatus: View {
    let health: CaptureHealth
    let fallbackName: String

    var body: some View {
        let name = health.deviceName.isEmpty ? fallbackName : health.deviceName
        StateLabel(state: health.state, text: name)
            .help(help(name: name))
    }

    private func help(name: String) -> String {
        var lines = ["\(name): \(health.state.title)"]
        if health.sampleRate > 0 {
            lines.append("\(Int(health.sampleRate)) Hz, \(health.channelCount) inputs")
        }
        if let error = health.lastError { lines.append(error) }
        return lines.joined(separator: "\n")
    }
}

private struct StateLabel: View {
    let state: CaptureState
    /// Device name; nil shows the state alone.
    let text: String?

    var body: some View {
        Label {
            if let text {
                Text(text)
                if state != .running { Text("— \(state.title)") }
            } else {
                Text(state.title)
            }
        } icon: {
            Image(systemName: "circle.fill").foregroundStyle(state.color)
        }
        .lineLimit(1)
    }
}

struct CaptureButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isCapturing {
            Button("Stop", systemImage: "stop.circle.fill", action: model.toggleCapture)
                .help("Stop capture and transcription (⌘.)")
        } else {
            Button("Start", systemImage: "record.circle", action: model.toggleCapture)
                .help("Start capture and transcription (⌘R)")
        }
    }
}

extension CaptureState {
    var title: String {
        switch self {
        case .stopped: "Not capturing"
        case .starting: "Starting…"
        case .running: "Capturing"
        case .recovering(let attempt): "Reconnecting (attempt \(attempt))"
        case .failed: "Capture failed"
        }
    }

    var color: Color {
        switch self {
        case .stopped: .gray
        case .starting, .recovering: .orange
        case .running: .green
        case .failed: .red
        }
    }
}

/// The Capture menu. Start and stop are separate keys so a double press can't
/// stop a running show; ⌘. is the usual Mac key for stopping.
struct CaptureCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Capture") {
            Button("Start Capture") { Task { await model.startCapture() } }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.isCapturing)
            Button("Stop Capture", action: model.stopCapture)
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!model.isCapturing)
        }
    }
}
