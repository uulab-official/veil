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
        return loopback(port: RecordedForwards.shared.read().agentHostPort ?? standardPort)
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
        LaunchRecordForwards(launchRecordAt: url).agentHostPort
    }

    /// Reads the launch record again on the next question. Called where a start has just written one.
    public static func launchRecordChanged() {
        RecordedForwards.shared.forget()
    }
}

/// The host port through which the Mac reaches the folder Windows shares.
public enum GuestSharedFolderEndpoint {
    public static let standardPort = QEMUWindowsSharedFolderTransport.guestSMBHostPort

    /// The port the latest start of this account's Windows forwards to the folder Windows shares. 18445
    /// when no start is recorded. Nil for a start that forwards none: its plan left the forward out
    /// because the port was taken, and nothing of that Windows listens there.
    public static func hostPort() -> Int? {
        hostPort(in: RecordedForwards.shared.read())
    }

    static func hostPort(in forwards: LaunchRecordForwards) -> Int? {
        forwards.isRecorded ? forwards.sharedFolderHostPort : standardPort
    }
}

/// The host ports a launch record's QEMU forwards into Windows.
struct LaunchRecordForwards: Equatable {
    /// False without a record that can be read.
    var isRecorded = false
    var agentHostPort: Int?
    var sharedFolderHostPort: Int?

    init() {}

    init(launchRecordAt url: URL) {
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder.veilDiagnostics.decode(QEMULaunchRecord.self, from: data) else {
            return
        }
        isRecorded = true
        agentHostPort = QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: record.arguments)
        sharedFolderHostPort = QEMUWindowsBootPlanner.sharedFolderHostPort(inArguments: record.arguments)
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

/// The forwards of the selected machine's latest launch record, read at most once a second: the answer is
/// asked for with every connection and every status line, some of them on the main thread.
private final class RecordedForwards: @unchecked Sendable {
    static let shared = RecordedForwards()

    private static let lifetime: TimeInterval = 1
    private let lock = NSLock()
    private var answer: (forwards: LaunchRecordForwards, readAt: Date)?

    func read(now: Date = Date()) -> LaunchRecordForwards {
        lock.lock()
        defer { lock.unlock() }
        if let answer {
            let age = now.timeIntervalSince(answer.readAt)
            if age >= 0, age < Self.lifetime {
                return answer.forwards
            }
        }
        let forwards = LaunchRecordForwards(launchRecordAt: JSONQEMULaunchRecordStore.defaultLatestRecordURL)
        answer = (forwards, now)
        return forwards
    }

    func forget() {
        lock.lock()
        defer { lock.unlock() }
        answer = nil
    }
}
