import SwiftUI
import WilcoCore

/// The View menu's Combined, Matrix and Activity, ticked for the one showing.
/// Each brings the main window forward, so the shortcuts also work from
/// Settings or the Show Report.
struct MainViewCommands: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        command("Combined", .combined, key: "1")
        command("Matrix", .matrix, key: "2")
        command("Activity", .activity, key: "3")
    }

    private func command(_ title: String, _ item: SidebarItem, key: KeyEquivalent) -> some View {
        // Choosing the ticked one again keeps it, so the new value is ignored.
        Toggle(title, isOn: Binding(
            get: { model.selection == item },
            set: { _ in
                model.selection = item
                openWindow(id: "main")
            }
        ))
        .keyboardShortcut(key, modifiers: .command)
    }
}
