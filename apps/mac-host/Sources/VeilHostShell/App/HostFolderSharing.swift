import AppKit
import Foundation
import VeilHostCore

/// A Mac folder the user chose, served over WebDAV and mapped in Windows as a drive
/// (docs/protocol.md § Mac Folder In Windows). Off until a folder is chosen: nothing on the Mac is visible to
/// Windows by default.
@MainActor
final class HostFolderSharing {
    static let shared = HostFolderSharing()
    static let folderDefaultsKey = "VeilHostFolderPath"
    static let driveLetter = "M"
    static let label = "Mac"

    private var server: HostFolderWebDAVServer?
    private var servedRoot: URL?
    private var port: UInt16 = 0
    private var token = ""
    /// The agent connection the folder was last mapped for; a new connection maps it again.
    private var mountedFor: String?
    private(set) var lastStatus: HostFolderStatus?

    var folder: URL? {
        guard let path = UserDefaults.standard.string(forKey: Self.folderDefaultsKey), !path.isEmpty else {
            return nil
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        // A folder saved before the policy existed is not served either; `sync` then takes the drive away.
        return HostFolderSharePolicy.refusal(for: url) == nil ? url : nil
    }

    /// Shares `url`, or stops sharing for nil. Returns why a folder was refused and leaves the current
    /// choice alone: see `HostFolderSharePolicy`.
    @discardableResult
    func setFolder(_ url: URL?) -> HostFolderSharePolicy.Refusal? {
        if let url, let refusal = HostFolderSharePolicy.refusal(for: url) {
            VeilLog.window.notice("Host folder refused: \(String(describing: refusal), privacy: .public)")
            return refusal
        }
        UserDefaults.standard.set(url?.path, forKey: Self.folderDefaultsKey)
        mountedFor = nil
        return nil
    }

    /// Cheap when nothing changed, so it runs on every agent poll.
    func sync(model: HostDashboardModel) async {
        guard let folder else {
            // Sharing was turned off: the drive goes away in Windows too, instead of pointing at a closed port.
            if server != nil || lastStatus?.isMounted == true {
                stopServing()
                lastStatus = await model.unmountHostFolder(driveLetter: Self.driveLetter)
            }
            return
        }
        guard model.hasLiveAgentConnection, model.health?.capabilities.hostFolder == true else {
            mountedFor = nil
            return
        }
        if servedRoot?.standardizedFileURL != folder.standardizedFileURL {
            stopServing()
            do {
                token = Self.makeToken()
                let server = HostFolderWebDAVServer(root: folder, token: token)
                port = try server.start()
                self.server = server
                servedRoot = folder
                mountedFor = nil
            } catch {
                VeilLog.window.notice("Host folder server did not start: \(String(describing: error), privacy: .public)")
                return
            }
        }
        let connection = "\(model.health?.agentVersion ?? "")#\(port)"
        guard mountedFor != connection else {
            return
        }
        let status = await model.mountHostFolder(port: Int(port), token: token, driveLetter: Self.driveLetter, label: Self.label)
        lastStatus = status
        if status?.isMounted == true {
            mountedFor = connection
        }
        VeilLog.window.notice("Host folder \(folder.path, privacy: .private) as \(Self.driveLetter, privacy: .public): mounted=\(status?.isMounted ?? false, privacy: .public) \(status?.message ?? "", privacy: .public)")
    }

    private func stopServing() {
        server?.stop()
        server = nil
        servedRoot = nil
        mountedFor = nil
    }

    /// 32 hex characters from the system RNG, within the protocol's token pattern.
    private static func makeToken() -> String {
        // The system generator traps rather than returning a weak value. `SecRandomCopyBytes`' status was
        // ignored here, so a failure would have shared the folder behind an all-zero token.
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Asks the user for a folder, from the menu.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Share with Windows")
        panel.message = String(localized: "Windows shows this folder as drive M:. Only this folder is shared.")
        if panel.runModal() == .OK, let url = panel.url, let refusal = setFolder(url) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Veil can't share this folder with Windows")
            alert.informativeText = Self.explanation(for: refusal)
            alert.runModal()
        }
    }

    /// Windows can write to the shared folder, so these say what that would have reached.
    static func explanation(for refusal: HostFolderSharePolicy.Refusal) -> String {
        switch refusal {
        case .homeFolder, .containsHomeFolder:
            return String(localized: "It contains your Library and other settings that run on this Mac. Choose a folder inside your home folder instead, such as Documents or Desktop.")
        case .library, .hiddenHomeFolder:
            return String(localized: "It holds settings and programs that run on this Mac, so Windows can't be given access to it.")
        case .systemFolder:
            return String(localized: "macOS and its apps run from this folder, so Windows can't be given access to it.")
        }
    }
}
