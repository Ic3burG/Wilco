import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import WilcoControl
import WilcoCore

/// Settings › Sharing: the browser viewer's switch, network, address, QR
/// code, certificate, pairing and paired viewers. Everything is visible and
/// one click away. Names and addresses of browsers come from the network,
/// so they are shown verbatim and never formatted as markdown.
struct SharingSettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var portText = ""
    @State private var portInvalid = false
    @FocusState private var portFocused: Bool
    @State private var confirmingNewCertificate = false
    @State private var confirmingRemoveAll = false

    private var sharing: SharingController { model.sharing }

    var body: some View {
        @Bindable var sharing = sharing
        Form {
            if sharing.stoppedUnexpectedly { stoppedSection }
            switchSection(isOn: $sharing.isOn)
            networkSection(interfaceID: $sharing.interfaceID)
            if sharing.isOn { addressSection }
            certificateSection
            pairingSection
            viewersSection
        }
        .formStyle(.grouped)
        .onAppear {
            sharing.refreshInterfaces()
            portText = String(sharing.port)
        }
        .onChange(of: sharing.port) { _, port in portText = String(port) }
        // Switching on or off drops any half-typed port, so the field always
        // shows the port actually in use.
        .onChange(of: sharing.isOn) { _, _ in
            portText = String(sharing.port)
            portInvalid = false
        }
        .confirmationDialog("Make a new certificate?", isPresented: $confirmingNewCertificate) {
            Button("Make New Certificate", role: .destructive) { sharing.makeNewCertificate() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every browser will show a certificate warning again and has to accept it. Paired viewers stay paired.")
        }
        .confirmationDialog("Remove all viewers?", isPresented: $confirmingRemoveAll) {
            Button("Remove All", role: .destructive) { sharing.removeAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every paired browser stops at once and has to pair again.")
        }
    }

    // MARK: Stopped

    /// Why sharing stopped by itself. After a network loss, Resume is offered
    /// only on that same interface, and only while it is back; sharing never
    /// restarts on its own (another network can look the same by address).
    private var stoppedSection: some View {
        Section {
            if let lost = sharing.lostNetwork {
                Label { Text(verbatim: "Sharing stopped: \(lost.displayName) was lost.") } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if let back = sharing.resumableNetwork {
                    Button {
                        sharing.resume()
                    } label: {
                        Text(verbatim: "Resume Sharing on \(back.displayName) (\(back.subnet.address))")
                    }
                    .help("Switch sharing on again on this network, with the same port and certificate")
                } else {
                    Text(verbatim: "Waiting for \(lost.displayName) to come back.").foregroundStyle(.secondary)
                }
            } else {
                // The reason is in the switch section's message.
                Label { Text("Sharing stopped by itself.") } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            Button("Dismiss") { sharing.dismissStopped() }
                .help("Hide this notice and the status-bar item")
        } footer: {
            SettingsFooter("Check that the Mac is back on the show network before resuming.",
                           more: "Wilco doesn't resume by itself: a guest network can use the same addresses as the show network, so only you can tell them apart.")
        }
    }

    // MARK: Switch

    private func switchSection(isOn: Binding<Bool>) -> some View {
        Section {
            Toggle("Share the live transcript", isOn: isOn)
            SettingsFooter("Viewers on this network can read every channel in a browser. Off when Wilco starts.",
                           more: "Only finished lines are sent: no rules, highlights, OSC or file names. A browser needs the pairing code and your Allow before it sees anything. Sharing is never remembered as on, so after a restart switch it on again and paired viewers reconnect by themselves.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if sharing.isStarting {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Starting…").foregroundStyle(.secondary)
                }
            }
            if let message = sharing.message {
                Label { Text(verbatim: message) } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
    }

    // MARK: Network and port

    private func networkSection(interfaceID: Binding<String?>) -> some View {
        Section {
            Picker("Network", selection: interfaceID) {
                if interfaceID.wrappedValue == nil {
                    Text("Pick a network").tag(String?.none)
                }
                ForEach(sharing.interfaces) { interface in
                    Text(verbatim: "\(interface.displayName) – \(interface.subnet.address)").tag(Optional(interface.id))
                }
                if let chosen = interfaceID.wrappedValue, !sharing.interfaces.contains(where: { $0.id == chosen }) {
                    Text(verbatim: "\(chosen) – not connected").tag(Optional(chosen))
                }
            }
            .disabled(sharing.isOn)
            LabeledContent("Port") {
                VStack(alignment: .trailing, spacing: 2) {
                    TextField("Port", text: $portText)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .focused($portFocused)
                        .onSubmit(commitPort)
                        // Clicking away commits too, so the field never shows
                        // a port that isn't the one in use.
                        .onChange(of: portFocused) { _, focused in if !focused { commitPort() } }
                        .onChange(of: portText) { _, _ in portInvalid = false }
                        .disabled(sharing.isOn)
                    if portInvalid {
                        Text("Use a port from 1024 to 65535")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        } footer: {
            SettingsFooter(sharing.isOn ? "Switch sharing off to change the network or port." : "Only browsers on this network can connect.",
                           more: "Wilco listens on the chosen network only and refuses connections from anywhere else, so guest Wi-Fi, the audio network or a VPN never see it unless you pick them. If the network drops while sharing, sharing stops and the status bar says so; resume it with one click once the Mac is back on that network.")
        }
    }

    private func commitPort() {
        let trimmed = portText.trimmingCharacters(in: .whitespaces)
        guard let value = Int(trimmed), SharingPreferences.portRange.contains(value) else {
            portInvalid = true
            return
        }
        sharing.port = UInt16(value)
        portText = String(sharing.port)
    }

    // MARK: Address

    /// Label and Copy button on one line, the full address below so a long name wraps instead of truncating.
    private func addressRow(_ label: LocalizedStringKey, value: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Button("Copy") { copy(value) }
                    .help(help)
            }
            Text(verbatim: value)
                .monospaced()
                .textSelection(.enabled)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var addressSection: some View {
        Section {
            if let address = sharing.address {
                addressRow("Address", value: address, help: "Copy the address")
                if let ip = sharing.ipAddress {
                    addressRow("Also", value: ip, help: "Copy the IP address, for devices that can't open the .local name")
                }
                HStack {
                    Spacer()
                    QRCodeView(text: address)
                        .frame(width: 140, height: 140)
                        .accessibilityLabel("QR code for the address")
                }
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Starting…").foregroundStyle(.secondary)
                }
            }
        } footer: {
            SettingsFooter("Suggest the .local address. The QR code holds the address only, never the code.",
                           more: "Browsers keep their pairing per address, so a device paired on the IP address has to pair again to use the .local one. Some Windows and Android devices can't open .local names; give them the IP address.")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Certificate

    private var certificateSection: some View {
        Section {
            LabeledContent("Certificate") {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let fingerprint = sharing.fingerprint {
                        Text(verbatim: "SHA-256 \(fingerprint)")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .multilineTextAlignment(.trailing)
                    } else {
                        Text("Made when sharing first switches on").foregroundStyle(.secondary)
                    }
                    InfoButton(text: "Browsers warn about this certificate because Wilco made it itself. A careful viewer can compare this fingerprint with the one their browser shows before accepting the warning.")
                }
            }
            Button("Make New Certificate…", systemImage: "arrow.triangle.2.circlepath") {
                confirmingNewCertificate = true
            }
            .help("Only if the key may have leaked. Every browser shows a warning again.")
        }
    }

    // MARK: Pairing

    private var pairingSection: some View {
        Section {
            if let code = sharing.code {
                HStack(alignment: .center, spacing: 16) {
                    Text(verbatim: code)
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                        .accessibilityLabel("Pairing code \(code)")
                    if let expiry = sharing.codeExpiry {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(SharingFormat.remaining(until: expiry, now: context.date))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Cancel") { sharing.cancelPairing() }
                        .help("Stop accepting this code")
                }
            } else {
                Button("Pair a Viewer…", systemImage: "plus") { sharing.pair() }
                    .disabled(!sharing.isOn || sharing.isStarting)
                    .help(sharing.isOn ? "Show a code to type into the browser" : "Switch sharing on first")
                if !sharing.isOn {
                    Text("Switch sharing on to pair a viewer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if sharing.showsWrongCodeWarning {
                Label {
                    Text("Many wrong codes from \(sharing.wrongAddresses) \(sharing.wrongAddresses == 1 ? "address" : "addresses") — check the address before you Allow.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .foregroundStyle(.orange)
            }
            ForEach(sharing.pending) { request in
                PendingRow(request: request, allow: { sharing.allow(request.id) }, deny: { sharing.deny(request.id) })
            }
        } footer: {
            SettingsFooter("The code works for \(SharingFormat.windowLength) or until you allow one browser.",
                           more: "The viewer opens the address, types the code and a name. You then see the request here with its IP address. Allow only a device you expect. A wrong code never closes the window, so nobody can stop you pairing.")
        }
    }

    // MARK: Viewers

    private var viewersSection: some View {
        Section {
            if sharing.viewers.isEmpty {
                Text("No paired viewers").foregroundStyle(.secondary)
            }
            ForEach(sharing.viewers) { viewer in
                HStack {
                    Image(systemName: viewer.connected ? "circle.fill" : "circle")
                        .foregroundStyle(viewer.connected ? .green : .secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: viewer.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(SharingFormat.seen(connected: viewer.connected, lastSeen: viewer.lastSeen))
                        .foregroundStyle(.secondary)
                    Button("Remove") { sharing.remove(viewer.id) }
                        .help("Forget this browser and close its view now")
                }
            }
            if !sharing.viewers.isEmpty {
                HStack {
                    Spacer()
                    Button("Remove All…", role: .destructive) { confirmingRemoveAll = true }
                        .help("Forget every paired browser. The certificate stays.")
                }
            }
        } header: {
            Text("Viewers")
        }
    }
}

/// A browser that sent the right code, waiting for Allow or Deny. Neither
/// button has a keyboard shortcut: Allow needs a real click, so a stray
/// Return elsewhere in Settings can never let a browser in.
private struct PendingRow: View {
    let request: PendingPairing
    let allow: () -> Void
    let deny: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "“\(request.name)” wants to view").lineLimit(1).truncationMode(.middle)
                Text(verbatim: request.address).monospaced()
                Text("Check this is the device's address").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Deny", action: deny)
                .help("Refuse this browser. The code keeps working.")
            Button("Allow", action: allow)
                .help("Let this browser read the transcript")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(.orange.opacity(0.12)))
    }
}

/// The address as a QR code: dark modules on white with a quiet zone, so a
/// phone can read it in dark mode too. Scaled without smoothing.
private struct QRCodeView: View {
    let text: String
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(10)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
            } else {
                Color.clear
            }
        }
        .task(id: text) { image = Self.make(text) }
    }

    static func make(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
