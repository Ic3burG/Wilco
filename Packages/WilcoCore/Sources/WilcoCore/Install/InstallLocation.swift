import Foundation

/// Where the running copy of Wilco lives, worked out from its bundle path.
///
/// Wilco is installed by dragging it from the disk image into Applications.
/// Two places it can run from by mistake need the user's help:
///
/// - **The disk image itself.** The app quits when the image is ejected,
///   and an update can't replace it on a read-only volume.
/// - **A translocated copy.** When a downloaded app is opened where it was
///   saved, without first being moved, macOS runs it from a hidden,
///   read-only path that changes every launch. It can't update itself there.
///
/// Anywhere else (Applications, an external drive, a build folder) is left
/// alone: those are deliberate.
public enum InstallLocation: Equatable, Sendable {
    case applications
    case diskImage
    case translocated
    case elsewhere

    /// - Parameters:
    ///   - bundlePath: the running app's bundle path.
    ///   - homeDirectory: the user's home folder, for `~/Applications`.
    ///   - isOnReadOnlyVolume: whether the bundle's volume is read-only.
    public static func classify(bundlePath: String, homeDirectory: String, isOnReadOnlyVolume: Bool) -> InstallLocation {
        let path = (bundlePath as NSString).standardizingPath
        let components = (path as NSString).pathComponents
        if components.contains("AppTranslocation") {
            return .translocated
        }
        var folders = ["/Applications"]
        let home = (homeDirectory as NSString).standardizingPath
        if home.hasPrefix("/"), home != "/" {
            folders.append(home + "/Applications")
        }
        if folders.contains(where: { path.hasPrefix($0 + "/") }) {
            return .applications
        }
        if isOnReadOnlyVolume, components.count > 2, components[1] == "Volumes" {
            return .diskImage
        }
        return .elsewhere
    }

    /// Whether to tell the user how to move Wilco into Applications.
    public var asksToMove: Bool { notice != nil }

    /// The notice's heading and text, or nil when nothing needs saying.
    public var notice: (title: String, text: String)? {
        switch self {
        case .diskImage:
            ("Move Wilco to your Applications folder",
             "Wilco is running from the disk image, so it will close when the disk image is ejected and can't update itself. Quit Wilco, drag it onto the Applications folder in the disk image's window, then open it from Applications.")
        case .translocated:
            ("Move Wilco to your Applications folder",
             "Wilco is running from a temporary copy that macOS makes for downloaded apps that haven't been moved, so it can't update itself. Quit Wilco, drag it from where you downloaded it (usually Downloads) into Applications, then open it from there.")
        case .applications, .elsewhere:
            nil
        }
    }
}
