import Darwin
import Foundation
import Testing

@testable import VeilHostCore

/// A TCP socket of this process listening on a port the system picked.
private final class TestListener {
    let descriptor: Int32
    let port: UInt16

    /// `address` is an IPv4 or IPv6 address written out. An IPv6 socket bound to `::` also takes IPv4
    /// connections when `bothFamilies` is set.
    init(_ address: String, bothFamilies: Bool = false) throws {
        let isIPv6 = address.contains(":")
        let socketDescriptor = socket(isIPv6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard socketDescriptor >= 0 else {
            throw POSIXError(.EIO)
        }
        var bound: Int32 = -1
        var assigned: UInt16 = 0
        if isIPv6 {
            var only: Int32 = bothFamilies ? 0 : 1
            setsockopt(socketDescriptor, IPPROTO_IPV6, IPV6_V6ONLY, &only, socklen_t(MemoryLayout<Int32>.size))
            var name = sockaddr_in6()
            name.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            name.sin6_family = sa_family_t(AF_INET6)
            inet_pton(AF_INET6, address, &name.sin6_addr)
            var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
            bound = withUnsafeMutablePointer(to: &name) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                    let result = bind(socketDescriptor, generic, length)
                    getsockname(socketDescriptor, generic, &length)
                    return result
                }
            }
            assigned = UInt16(bigEndian: name.sin6_port)
        } else {
            var name = sockaddr_in()
            name.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            name.sin_family = sa_family_t(AF_INET)
            inet_pton(AF_INET, address, &name.sin_addr)
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            bound = withUnsafeMutablePointer(to: &name) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                    let result = bind(socketDescriptor, generic, length)
                    getsockname(socketDescriptor, generic, &length)
                    return result
                }
            }
            assigned = UInt16(bigEndian: name.sin_port)
        }
        guard bound == 0, listen(socketDescriptor, 4) == 0, assigned != 0 else {
            close(socketDescriptor)
            throw POSIXError(.EADDRNOTAVAIL)
        }
        descriptor = socketDescriptor
        port = assigned
    }

    func stop() {
        close(descriptor)
    }
}

@Suite("Whose process listens on a port of this Mac")
struct LocalListenerOwnerTests {
    private let loopback4: [UInt8] = [127, 0, 0, 1]
    private let loopback6: [UInt8] = Array(repeating: 0, count: 15) + [1]

    @Test("A loopback listener of this account is found, and gone once it is closed")
    func findsItsOwnListener() throws {
        let listener = try TestListener("127.0.0.1")
        let url = try #require(URL(string: "ws://127.0.0.1:\(listener.port)"))

        #expect(LocalListenerOwner.listenerPIDs(port: listener.port, reaching: loopback4) == [getpid()])
        #expect(LocalListenerOwner.thisAccountHolds(url))
        // The same address written the short way a connection also accepts.
        #expect(LocalListenerOwner.thisAccountHolds(try #require(URL(string: "ws://127.1:\(listener.port)"))))

        listener.stop()
        #expect(LocalListenerOwner.listenerPIDs(port: listener.port, reaching: loopback4).isEmpty)
        #expect(!LocalListenerOwner.thisAccountHolds(url))
    }

    @Test("The holder of a port is named by its process")
    func namesTheHolder() throws {
        let listener = try TestListener("127.0.0.1")
        defer { listener.stop() }

        let holder = try #require(LocalListenerOwner.holderDescription(port: listener.port, reaching: loopback4))
        #expect(holder.hasSuffix("(process \(getpid()))"))
        #expect(holder.count > "(process \(getpid()))".count)
        // And through the rule QEMU names when it cannot listen there.
        #expect(QEMUVMRuntimeBooter.holder(of: .init(isTCP: true, address: "127.0.0.1", port: listener.port)) == holder)
        #expect(QEMUVMRuntimeBooter.holder(of: .init(isTCP: true, address: "", port: listener.port)) == holder)
    }

    @Test("A listener is matched with the address a connection would reach it by")
    func matchesTheAddressFamily() throws {
        let onlyIPv6 = try TestListener("::1")
        defer { onlyIPv6.stop() }
        #expect(LocalListenerOwner.listenerPIDs(port: onlyIPv6.port, reaching: loopback6) == [getpid()])
        // Another program of this account may hold the same port number in the other family, so these
        // say only that this process is not what was found.
        #expect(!LocalListenerOwner.listenerPIDs(port: onlyIPv6.port, reaching: loopback4).contains(getpid()))
        #expect(LocalListenerOwner.thisAccountHolds(try #require(URL(string: "ws://[::1]:\(onlyIPv6.port)"))))

        let onlyIPv4 = try TestListener("127.0.0.1")
        defer { onlyIPv4.stop() }
        #expect(!LocalListenerOwner.listenerPIDs(port: onlyIPv4.port, reaching: loopback6).contains(getpid()))
    }

    @Test("A listener on every address is reached over loopback too")
    func countsListenersOnEveryAddress() throws {
        let everyIPv4 = try TestListener("0.0.0.0")
        defer { everyIPv4.stop() }
        #expect(LocalListenerOwner.listenerPIDs(port: everyIPv4.port, reaching: loopback4) == [getpid()])
        #expect(!LocalListenerOwner.listenerPIDs(port: everyIPv4.port, reaching: loopback6).contains(getpid()))

        let bothFamilies = try TestListener("::", bothFamilies: true)
        defer { bothFamilies.stop() }
        #expect(LocalListenerOwner.listenerPIDs(port: bothFamilies.port, reaching: loopback4) == [getpid()])
        #expect(LocalListenerOwner.listenerPIDs(port: bothFamilies.port, reaching: loopback6) == [getpid()])
    }

    @Test("A socket bound to another address of the family is not the one reached")
    func ignoresOtherAddresses() {
        let boundTo127_0_0_1: [UInt8] = Array(repeating: 0, count: 12) + [127, 0, 0, 1]
        let ipv4 = UInt8(INI_IPV4)
        let ipv6 = UInt8(INI_IPV6)

        #expect(LocalListenerOwner.reaches([127, 0, 0, 1], flags: ipv4, localAddress: boundTo127_0_0_1))
        #expect(!LocalListenerOwner.reaches([127, 0, 0, 2], flags: ipv4, localAddress: boundTo127_0_0_1))
        // An IPv6 socket whose address happens to end in the same bytes.
        #expect(!LocalListenerOwner.reaches([127, 0, 0, 1], flags: ipv6, localAddress: boundTo127_0_0_1))
        #expect(!LocalListenerOwner.reaches(loopback6, flags: ipv4, localAddress: loopback6))
        #expect(!LocalListenerOwner.reaches([127, 0, 0, 1], flags: ipv4, localAddress: [127, 0, 0, 1]))
    }

    @Test("Only an address of this Mac is looked up")
    func readsWhereAHostPoints() {
        let none: () -> [[UInt8]] = { [] }
        let lan: [UInt8] = [192, 0, 2, 7]

        #expect(LocalListenerOwner.destination(forHost: "127.0.0.1", interfaceAddresses: none) == .local(loopback4))
        #expect(LocalListenerOwner.destination(forHost: "127.9.8.7", interfaceAddresses: none) == .local([127, 9, 8, 7]))
        #expect(LocalListenerOwner.destination(forHost: "127.1", interfaceAddresses: none) == .local(loopback4))
        #expect(LocalListenerOwner.destination(forHost: "::1", interfaceAddresses: none) == .local(loopback6))
        #expect(LocalListenerOwner.destination(forHost: "::ffff:127.0.0.1", interfaceAddresses: none) == .local(loopback4))

        #expect(LocalListenerOwner.destination(forHost: "192.0.2.7", interfaceAddresses: none) == .elsewhere)
        #expect(LocalListenerOwner.destination(forHost: "192.0.2.7", interfaceAddresses: { [lan] }) == .local(lan))
        #expect(LocalListenerOwner.destination(forHost: "windows.example", interfaceAddresses: none) == .elsewhere)

        for unpinned in ["localhost", "LocalHost", "localhost.", "veil.localhost", "0.0.0.0", "::"] {
            #expect(LocalListenerOwner.destination(forHost: unpinned, interfaceAddresses: none) == .localUnpinned)
        }
    }

    @Test("A host that is not one address of this Mac is answered without a lookup")
    func answersForHostsItCannotMatch() throws {
        let listener = try TestListener("127.0.0.1")
        defer { listener.stop() }

        // Reached over IPv4 or IPv6, whichever answers first, so this account's listener settles nothing.
        #expect(!LocalListenerOwner.thisAccountHolds(try #require(URL(string: "ws://localhost:\(listener.port)"))))
        // Another machine: no account of this Mac can be listening there.
        #expect(LocalListenerOwner.thisAccountHolds(try #require(URL(string: "ws://192.0.2.7:\(listener.port)"))))
        #expect(LocalListenerOwner.thisAccountHolds(try #require(URL(string: "ws://windows.example:18444"))))
    }

    @Test("The port is the one written, or the scheme's")
    func readsThePort() throws {
        #expect(LocalListenerOwner.port(of: try #require(URL(string: "ws://127.0.0.1:18444"))) == 18_444)
        #expect(LocalListenerOwner.port(of: try #require(URL(string: "ws://127.0.0.1"))) == 80)
        #expect(LocalListenerOwner.port(of: try #require(URL(string: "wss://127.0.0.1/agent"))) == 443)
        #expect(LocalListenerOwner.port(of: try #require(URL(string: "file:///tmp/agent"))) == nil)
    }
}
