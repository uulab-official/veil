import Darwin
import Foundation

/// One request/reply exchange on QEMU's QMP unix socket, closed as soon as every reply has arrived.
///
/// The client used to pipe its lines through `nc`. QEMU never closes a QMP connection, so `nc` returned
/// only after its idle timeout: every pause, resume, balloon, or USB command took at least a second more
/// than QEMU did. QEMU also serves one QMP client at a time, so that idle second kept `veil-vmctl` and
/// Veil's other QMP users waiting. Connecting here, and leaving the moment the last id is answered,
/// removes both. A connection is still made per call rather than kept open, for the same reason: a
/// connection Veil held would lock every other client out.
public enum QMPSocketExchange {
    /// Sends `lines`, then reads until every id in `expectedIds` has a reply, the socket goes quiet for
    /// `idleTimeout` seconds, or QEMU closes it. Returns everything read, or nil when it could not connect.
    public static func exchange(
        socketPath: String,
        lines: [String],
        expectedIds: Set<String>,
        idleTimeout: TimeInterval
    ) -> String? {
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return nil }
        defer { close(socket) }

        var noSigPipe: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
            buffer[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        let request = Data(lines.map { $0 + "\n" }.joined().utf8)
        let wrote = request.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let sent = send(socket, buffer.baseAddress! + offset, buffer.count - offset, 0)
                if sent < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += sent
            }
            return true
        }
        guard wrote else { return nil }

        var received = Data()
        var answered = Set<String>()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let idleMilliseconds = Int32(max(0.05, idleTimeout) * 1000)
        while !expectedIds.isSubset(of: answered) {
            var descriptor = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, idleMilliseconds)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            guard ready > 0 else { break }
            let count = recv(socket, &chunk, chunk.count, 0)
            if count < 0 {
                if errno == EINTR { continue }
                break
            }
            guard count > 0 else { break }
            received.append(contentsOf: chunk[0..<count])
            answered = repliedIds(in: received)
        }
        return String(decoding: received, as: UTF8.self)
    }

    /// The ids of the complete reply lines in `data`.
    static func repliedIds(in data: Data) -> Set<String> {
        var ids = Set<String>()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["return"] != nil || object["error"] != nil,
                  let id = object["id"] as? String else {
                continue
            }
            ids.insert(id)
        }
        return ids
    }
}
