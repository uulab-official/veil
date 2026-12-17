import Foundation

/// The secret that keeps other accounts on the Mac off a Windows agent from before the challenge handshake.
///
/// The agent's port is forwarded to 127.0.0.1, which every account on the Mac can open, and its connection
/// types into Windows, starts programs, and reads the clipboard. Veil hands Windows a random token as an
/// SMBIOS OEM string through `-smbios type=11,path=` (the path, so the token is not in QEMU's arguments,
/// which other accounts can list), and an agent that finds it refuses connections without it in
/// `X-Veil-Agent-Token`; see `AgentAccessToken` in the agent.
///
/// The token is sent, so whatever answers on the port learns it. An agent that knows the challenge
/// handshake takes only that and ignores the token (`GuestAgentChallenge`); Veil presents the token only to
/// an agent that turned the challenge down. `GuestAgentAccessStore` keeps both secrets, new for every cold
/// boot.
public enum GuestAgentAccessToken {
    public static let headerName = "X-Veil-Agent-Token"
    public static let oemStringPrefix = "org.uulab.veil.agent-token="

    /// The token in a file that holds the OEM string, or nil.
    public static func load(fileURL: URL) -> String? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8),
              text.hasPrefix(oemStringPrefix) else {
            return nil
        }
        let token = String(text.dropFirst(oemStringPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.count >= 32 && token.allSatisfy(\.isHexDigit) ? token : nil
    }

    /// QEMU's arguments for one OEM string kept in a file. QEMU option values escape a comma by doubling it.
    public static func smbiosArguments(fileURL: URL) -> [String] {
        ["-smbios", "type=11,path=\(fileURL.path.replacingOccurrences(of: ",", with: ",,"))"]
    }

    /// A WebSocket request carrying the token, when there is one.
    public static func request(for url: URL, token: String?) -> URLRequest {
        var request = URLRequest(url: url)
        if let token {
            request.setValue(token, forHTTPHeaderField: headerName)
        }
        return request
    }
}
