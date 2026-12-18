import Foundation

/// Where the host reaches the agent of the Windows this Mac account runs.
///
/// QEMU forwards a port of 127.0.0.1 to the agent's port in Windows. The host port is 18444 unless
/// something this account does not run held it when Windows started: then that start took a free port, and
/// the launch record of its QEMU is the one place the port is written. Whoever connects asks here instead
/// of assuming 18444, so a second account on the Mac reaches its own Windows and not the first account's.
public enum GuestAgentEndpoint {
    public static let environmentKey = "VEIL_AGENT_URL"
    public static let standardPort = QEMUWindowsBootPlanner.guestAgentHostPort

    public static func loopback(port: Int) -> String {
        "ws://\(QEMUWindowsSharedFolderTransport.hostForwardAddress):\(port)"
    }

    /// The address when no start has said otherwise.
    public static let standard = loopback(port: standardPort)

    public static var standardURL: URL {
        var components = URLComponents()
        components.scheme = "ws"
        components.host = QEMUWindowsSharedFolderTransport.hostForwardAddress
        components.port = standardPort
        return components.url ?? URL(fileURLWithPath: "/")
    }

    /// `VEIL_AGENT_URL` when it is set; otherwise the port the latest start of this account's Windows
    /// forwards, and 18444 when no start is recorded.
    public static func current(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let explicit = environment[environmentKey], !explicit.isEmpty {
            return explicit
        }
        return loopback(port: RecordedAgentForward.shared.port() ?? standardPort)
    }

    public static func currentURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        URL(string: current(environment: environment)) ?? standardURL
    }

    /// The endpoint as a URL, or the standard one for text that is not a URL.
    public static func url(for endpoint: String) -> URL {
        URL(string: endpoint) ?? standardURL
    }

    /// The host port the QEMU of a launch record forwards to the agent. Nil without a record, and for one
    /// whose arguments carry no such forward.
    public static func hostPort(inLaunchRecordAt url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder.veilDiagnostics.decode(QEMULaunchRecord.self, from: data) else {
            return nil
        }
        return QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: record.arguments)
    }

    /// Reads the launch record again on the next question. Called where a start has just written one.
    public static func launchRecordChanged() {
        RecordedAgentForward.shared.forget()
    }
}

/// Where a connection to the agent goes, asked for each new connection: one opened after Windows started
/// again on another host port goes to that port without the transport being rebuilt.
public struct GuestAgentAddress: Sendable {
    private let resolve: @Sendable () -> URL

    public init(_ resolve: @escaping @Sendable () -> URL) {
        self.resolve = resolve
    }

    public static func fixed(_ url: URL) -> GuestAgentAddress {
        GuestAgentAddress { url }
    }

    /// `VEIL_AGENT_URL`, or the forward of the Windows this account runs; see ``GuestAgentEndpoint``.
    public static let runningWindows = GuestAgentAddress { GuestAgentEndpoint.currentURL() }

    public var url: URL {
        resolve()
    }
}

/// The agent forward of the selected machine's latest launch record, read at most once a second: the
/// answer is asked for with every connection and every status line, some of them on the main thread.
private final class RecordedAgentForward: @unchecked Sendable {
    static let shared = RecordedAgentForward()

    private static let lifetime: TimeInterval = 1
    private let lock = NSLock()
    private var answer: (port: Int?, readAt: Date)?

    func port(now: Date = Date()) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        if let answer {
            let age = now.timeIntervalSince(answer.readAt)
            if age >= 0, age < Self.lifetime {
                return answer.port
            }
        }
        let port = GuestAgentEndpoint.hostPort(inLaunchRecordAt: JSONQEMULaunchRecordStore.defaultLatestRecordURL)
        answer = (port, now)
        return port
    }

    func forget() {
        lock.lock()
        defer { lock.unlock() }
        answer = nil
    }
}
