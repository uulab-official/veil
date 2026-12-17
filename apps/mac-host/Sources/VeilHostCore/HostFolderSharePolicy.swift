import Foundation

/// Which Mac folders may be handed to Windows as a drive.
///
/// The share is writable, so whatever runs in Windows can add and change files in it. For most folders that
/// is the point. For a few it is a way out of the virtual machine: a file written to `~/Library/LaunchAgents`
/// or over `~/.zshrc` runs on the Mac the next time the user logs in or opens a terminal, and the home
/// folder contains both. Those folders, and the system's own, are refused; Documents, Desktop, Downloads,
/// project folders, and other volumes are not.
public enum HostFolderSharePolicy {
    public enum Refusal: Equatable, Sendable {
        /// The startup volume itself, or a folder that contains the home folder.
        case containsHomeFolder
        /// The home folder: it holds `Library` and the shell's startup files.
        case homeFolder
        /// `~/Library` or something in it.
        case library
        /// A hidden folder in the home folder, such as `~/.ssh` or `~/.config`.
        case hiddenHomeFolder
        /// A folder macOS or installed apps run from.
        case systemFolder
    }

    /// Folders the system and its apps load code or configuration from.
    static let systemFolders = [
        "/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/opt",
        "/etc", "/var", "/private/etc", "/private/var", "/dev", "/cores"
    ]

    /// Why `folder` cannot be shared, or nil when it can.
    ///
    /// Paths are compared after resolving symlinks, so a link to the home folder is the home folder.
    public static func refusal(
        for folder: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Refusal? {
        let path = normalized(folder)
        let homePath = normalized(home)

        if path == homePath {
            return .homeFolder
        }
        if path == "/" || path == "/Volumes" || isInside(homePath, path) {
            return .containsHomeFolder
        }
        if isInside(path, homePath) {
            let first = path.dropFirst(homePath.count).split(separator: "/").first.map(String.init) ?? ""
            if first == "Library" {
                return .library
            }
            if first.hasPrefix(".") {
                return .hiddenHomeFolder
            }
            return nil
        }
        // Temporary folders live under /var and are no system folders. Both spellings: resolving a path
        // that exists drops the /private prefix, and one that does not exist keeps it.
        for temporary in ["/var/folders", "/tmp", "/private/var/folders", "/private/tmp"]
        where isInside(path, temporary) {
            return nil
        }
        for system in systemFolders where path == system || isInside(path, system) {
            return .systemFolder
        }
        return nil
    }

    /// Whether `path` is strictly inside `folder`.
    private static func isInside(_ path: String, _ folder: String) -> Bool {
        folder == "/" ? path != "/" : path.hasPrefix(folder + "/")
    }

    private static func normalized(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
