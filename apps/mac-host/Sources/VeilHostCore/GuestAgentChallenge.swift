import CryptoKit
import Foundation

/// The handshake in which Veil and the Windows agent each prove they hold the machine's agent key, without
/// either sending it.
///
/// The agent's port is forwarded to 127.0.0.1, where any account on the Mac can listen once QEMU is gone.
/// A secret sent in a header (`GuestAgentAccessToken`) is learned by whatever answers there, and nothing
/// showed Veil that the answer came from its own Windows. The key is a second SMBIOS OEM string,
/// `org.uulab.veil.agent-key=<64 hex digits>`, new for every cold boot, and it never crosses the connection.
///
/// Veil asks with `X-Veil-Agent-Auth: challenge-v1` and a nonce in `X-Veil-Host-Nonce`. The agent answers
/// the upgrade with its own nonce and `X-Veil-Agent-Proof`, an HMAC-SHA256 under the key over both nonces.
/// Veil checks it, then sends `auth.proof` as the connection's first message: its own HMAC over the same
/// nonces under another label. Each proof covers the other side's fresh nonce, so a recorded one is useless.
/// `AgentChallenge` in the agent is the other half; docs/protocol.md has the exact bytes and a test vector.
public enum GuestAgentChallenge {
    public static let authHeaderName = "X-Veil-Agent-Auth"
    public static let scheme = "challenge-v1"
    public static let hostNonceHeaderName = "X-Veil-Host-Nonce"
    public static let agentNonceHeaderName = "X-Veil-Agent-Nonce"
    public static let agentProofHeaderName = "X-Veil-Agent-Proof"
    public static let oemStringPrefix = "org.uulab.veil.agent-key="

    static let keyByteCount = 32
    static let nonceByteCount = 32
    private static let proofContext = "veil-agent-auth-v1"

    /// The key in a file that holds the OEM string, or nil.
    public static func loadKey(fileURL: URL) -> Data? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8),
              text.hasPrefix(oemStringPrefix) else {
            return nil
        }
        let hex = String(text.dropFirst(oemStringPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.count == keyByteCount * 2 else {
            return nil
        }
        return data(fromHex: hex)
    }

    public static func newNonce() -> String {
        hex(randomBytes(nonceByteCount))
    }

    /// A nonce or a proof as both sides write it: 64 hex digits.
    static func isNonce(_ value: String?) -> Bool {
        guard let value, value.count == nonceByteCount * 2 else {
            return false
        }
        return value.allSatisfy(\.isHexDigit) && value.allSatisfy(\.isASCII)
    }

    /// What the agent sends in `X-Veil-Agent-Proof`.
    static func agentProof(key: Data, hostNonce: String, agentNonce: String) -> String {
        hex(Data(proof(key: key, role: "agent", hostNonce: hostNonce, agentNonce: agentNonce)))
    }

    /// What Veil sends in `auth.proof`.
    static func hostProof(key: Data, hostNonce: String, agentNonce: String) -> String {
        hex(Data(proof(key: key, role: "host", hostNonce: hostNonce, agentNonce: agentNonce)))
    }

    /// A handshake that asks for the challenge. It carries no secret.
    static func request(for url: URL, hostNonce: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(scheme, forHTTPHeaderField: authHeaderName)
        request.setValue(hostNonce, forHTTPHeaderField: hostNonceHeaderName)
        return request
    }

    /// Whether the answer to a handshake took up the challenge at all. An agent from before it answers
    /// without these headers.
    static func offersChallenge(_ response: HTTPURLResponse?) -> Bool {
        response?.value(forHTTPHeaderField: authHeaderName)?
            .trimmingCharacters(in: .whitespaces)
            .caseInsensitiveCompare(scheme) == .orderedSame
    }

    /// The agent's nonce, when the answer proves the key for `hostNonce`; nil when it does not.
    static func provenAgentNonce(in response: HTTPURLResponse, key: Data, hostNonce: String) -> String? {
        guard let agentNonce = response.value(forHTTPHeaderField: agentNonceHeaderName)?
                .trimmingCharacters(in: .whitespaces),
              isNonce(agentNonce),
              let presented = response.value(forHTTPHeaderField: agentProofHeaderName)?
                .trimmingCharacters(in: .whitespaces),
              isNonce(presented),
              let presentedCode = data(fromHex: presented) else {
            return nil
        }
        // Compared in constant time.
        let isValid = HMAC<SHA256>.isValidAuthenticationCode(
            presentedCode,
            authenticating: proofText(role: "agent", hostNonce: hostNonce, agentNonce: agentNonce),
            using: SymmetricKey(data: key)
        )
        return isValid ? agentNonce.lowercased() : nil
    }

    /// The `auth.proof` message for these nonces.
    static func proofMessage(key: Data, hostNonce: String, agentNonce: String) -> String {
        let proof = hostProof(key: key, hostNonce: hostNonce, agentNonce: agentNonce)
        return #"{"type":"\#(MessageType.authProof.rawValue)","protocolVersion":\#(VeilProtocol.version),"proof":"\#(proof)"}"#
    }

    static func randomBytes(_ count: Int) -> Data {
        // The system generator is the kernel's; it cannot fail or run short.
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    static func data(fromHex text: String) -> Data? {
        guard text.count.isMultiple(of: 2), text.allSatisfy(\.isASCII) else {
            return nil
        }
        var bytes = Data(capacity: text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index ..< next], radix: 16) else {
                return nil
            }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    private static func proofText(role: String, hostNonce: String, agentNonce: String) -> Data {
        Data("\(proofContext)\n\(role)\n\(hostNonce.lowercased())\n\(agentNonce.lowercased())".utf8)
    }

    private static func proof(
        key: Data,
        role: String,
        hostNonce: String,
        agentNonce: String
    ) -> HMAC<SHA256>.MAC {
        HMAC<SHA256>.authenticationCode(
            for: proofText(role: role, hostNonce: hostNonce, agentNonce: agentNonce),
            using: SymmetricKey(data: key)
        )
    }
}
