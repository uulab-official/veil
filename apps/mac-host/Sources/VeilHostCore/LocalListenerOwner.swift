import Darwin
import Foundation

/// Whether what a connection to a port of this Mac reaches was started by this Mac account.
///
/// QEMU forwards the agent's port from 127.0.0.1, and any account on the Mac may listen there while Windows
/// is off. A process of another account cannot be inspected (`proc_pidfdinfo` refuses), so a listening
/// socket found here belongs to this account. When none is found, another account holds the port or nothing
/// listens on it.
public enum LocalListenerOwner {
    enum Destination: Equatable {
        /// An address of this Mac, as 4 or 16 bytes.
        case local([UInt8])
        /// This Mac, but not one address a listener can be matched with: `localhost` may be reached over
        /// IPv4 or IPv6, and the unspecified address over any.
        case localUnpinned
        /// Another machine, as far as the host says.
        case elsewhere
    }

    /// True when a connection to `url` ends at a listener this account started, and for a URL that does not
    /// name this Mac. False when the port is another account's, when nothing listens, and for `localhost`
    /// and the unspecified address, which do not say which listener is reached.
    public static func thisAccountHolds(_ url: URL) -> Bool {
        guard let host = url.host, let port = port(of: url) else {
            return false
        }
        switch destination(forHost: host) {
        case .elsewhere:
            return true
        case .localUnpinned:
            return false
        case .local(let address):
            return !listenerPIDs(port: port, reaching: address).isEmpty
        }
    }

    static func port(of url: URL) -> UInt16? {
        if let port = url.port {
            return UInt16(exactly: port)
        }
        switch url.scheme?.lowercased() {
        case "ws", "http": return 80
        case "wss", "https": return 443
        default: return nil
        }
    }

    static func destination(
        forHost host: String,
        interfaceAddresses: () -> [[UInt8]] = interfaceAddresses
    ) -> Destination {
        let name = host.lowercased()
        if name == "localhost" || name == "localhost." || name.hasSuffix(".localhost") {
            return .localUnpinned
        }
        guard let address = addressBytes(of: host) else {
            return .elsewhere
        }
        if address.allSatisfy({ $0 == 0 }) {
            return .localUnpinned
        }
        let isLoopback = address.count == 4 ? address[0] == 127 : address == loopback6
        if isLoopback || interfaceAddresses().contains(address) {
            return .local(address)
        }
        return .elsewhere
    }

    /// The processes of this account with a TCP socket listening on `port` that a connection to `address`
    /// (4 or 16 bytes) reaches: one bound to that address, or to every address of its family.
    static func listenerPIDs(port: UInt16, reaching address: [UInt8]) -> [pid_t] {
        ownProcessIDs().filter { process($0, listensOn: port, reaching: address) }
    }

    /// Whether one process has a TCP socket listening on `port` that a connection to `address` reaches.
    /// False for a process of another account, whose sockets cannot be read.
    static func process(_ pid: pid_t, listensOn port: UInt16, reaching address: [UInt8]) -> Bool {
        for descriptor in socketDescriptors(of: pid) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, descriptor, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP) else {
                continue
            }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == TSI_S_LISTEN else {
                continue
            }
            // The port is kept as it travels, most significant byte first.
            let localPort = UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport).bigEndian
            guard localPort == port else {
                continue
            }
            let localAddress = withUnsafeBytes(of: tcp.tcpsi_ini.insi_laddr) { Array($0) }
            if reaches(address, flags: tcp.tcpsi_ini.insi_vflag, localAddress: localAddress) {
                return true
            }
        }
        return false
    }

    /// This account's process listening on a port, named for a message: `qemu-system-aarch64 (process 412)`.
    /// Nil when no process of this account listens there.
    static func holderDescription(port: UInt16, reaching address: [UInt8]) -> String? {
        listenerPIDs(port: port, reaching: address).first.map(description(ofProcess:))
    }

    /// This account's QEMU listening on a port of 127.0.0.1, named for a message. Nil when no process of
    /// this account listens there, and when the one that does is not a QEMU.
    public static func emulatorDescription(loopbackPort port: Int) -> String? {
        guard let port = UInt16(exactly: port) else {
            return nil
        }
        return listenerPIDs(port: port, reaching: [127, 0, 0, 1])
            .first { pid in
                isEmulator(name: name(ofProcess: pid), commandLine: { LocalVMRuntimeService.processCommandLine(pid: pid) })
            }
            .map(description(ofProcess:))
    }

    /// Whether a process is QEMU's system emulator. Its name says so for a `qemu-system-*` program. A QEMU
    /// run through another program, as UTM's launcher runs it, has that program's name, so the command
    /// line is asked the way the rest of the runtime asks it. It is read only when the name does not tell.
    static func isEmulator(name: String, commandLine: () -> String?) -> Bool {
        name.hasPrefix("qemu-system-")
            || commandLine().map(LocalVMRuntimeService.isQEMUSystemEmulatorCommand) == true
    }

    /// Whether this account's process `pid` listens on a port of 127.0.0.1.
    static func listens(_ pid: pid_t, onLoopbackPort port: Int) -> Bool {
        guard let port = UInt16(exactly: port) else {
            return false
        }
        return process(pid, listensOn: port, reaching: [127, 0, 0, 1])
    }

    static func name(ofProcess pid: pid_t) -> String {
        var name = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &name, UInt32(name.count))
        return length > 0 ? String(decoding: name.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : ""
    }

    static func description(ofProcess pid: pid_t) -> String {
        let text = name(ofProcess: pid)
        return text.isEmpty ? "process \(pid)" : "\(text) (process \(pid))"
    }

    /// `localAddress` is the 16 bytes the kernel reports: an IPv6 address, or an IPv4 one in the last four.
    /// A socket for both families that is bound to every address reports sixteen zero bytes.
    static func reaches(_ address: [UInt8], flags: UInt8, localAddress: [UInt8]) -> Bool {
        guard localAddress.count == 16 else {
            return false
        }
        if address.count == 4 {
            guard flags & UInt8(INI_IPV4) != 0 else {
                return false
            }
            let bound = Array(localAddress[12...])
            return bound == address || bound.allSatisfy { $0 == 0 }
        }
        guard address.count == 16, flags & UInt8(INI_IPV6) != 0 else {
            return false
        }
        return localAddress == address || localAddress.allSatisfy { $0 == 0 }
    }

    private static let loopback6: [UInt8] = Array(repeating: 0, count: 15) + [1]

    /// The bytes of an address written out, or nil for a name. IPv4 is read the way a connection reads it,
    /// so `127.1` is 127.0.0.1 here too.
    static func addressBytes(of host: String) -> [UInt8]? {
        var four = in_addr()
        if inet_aton(host, &four) == 1 {
            return withUnsafeBytes(of: four) { Array($0) }
        }
        var sixteen = in6_addr()
        if inet_pton(AF_INET6, host, &sixteen) == 1 {
            let bytes = withUnsafeBytes(of: sixteen) { Array($0) }
            // ::ffff:a.b.c.d is that IPv4 address.
            let mappedPrefix: [UInt8] = Array(repeating: 0, count: 10) + [0xff, 0xff]
            return Array(bytes[..<12]) == mappedPrefix ? Array(bytes[12...]) : bytes
        }
        return nil
    }

    static func interfaceAddresses() -> [[UInt8]] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else {
            return []
        }
        defer { freeifaddrs(first) }
        var addresses: [[UInt8]] = []
        var next = first
        while let entry = next {
            next = entry.pointee.ifa_next
            guard let socketAddress = entry.pointee.ifa_addr else {
                continue
            }
            switch Int32(socketAddress.pointee.sa_family) {
            case AF_INET:
                socketAddress.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    addresses.append(withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) })
                }
            case AF_INET6:
                socketAddress.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    addresses.append(withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) })
                }
            default:
                break
            }
        }
        return addresses
    }

    private static func ownProcessIDs() -> [pid_t] {
        let account = geteuid()
        let stride = Int32(MemoryLayout<pid_t>.stride)
        let needed = proc_listpids(UInt32(PROC_UID_ONLY), account, nil, 0)
        guard needed > 0 else {
            return []
        }
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(needed / stride) + 64)
        let used = proc_listpids(UInt32(PROC_UID_ONLY), account, &pids, Int32(pids.count) * stride)
        guard used > 0 else {
            return []
        }
        return pids.prefix(Int(used / stride)).filter { $0 > 0 }
    }

    private static func socketDescriptors(of pid: pid_t) -> [Int32] {
        let stride = Int32(MemoryLayout<proc_fdinfo>.stride)
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else {
            return []
        }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed / stride) + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count) * stride)
        guard used > 0 else {
            return []
        }
        return descriptors.prefix(Int(used / stride))
            .filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) }
            .map(\.proc_fd)
    }
}
