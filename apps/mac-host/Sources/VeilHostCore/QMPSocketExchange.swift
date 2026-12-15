import Darwin
import Foundation

/// One request/reply exchange on a QEMU QMP or human-monitor unix socket, closed as soon as every reply
/// has arrived.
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
        exchange(socketPath: socketPath, lines: lines, idleTimeout: idleTimeout) { received in
            expectedIds.isSubset(of: repliedIds(in: received))
        }
    }

    /// Sends QMP command lines (the first normally `qmp_capabilities`) that carry no ids, and waits for one
    /// reply per line. Returns nil when the socket did not connect, 0 when every line got a `return`, and 1
    /// when a reply was missing or was an `error`.
    public static func sendQMP(socketPath: String, lines: [String], idleTimeout: TimeInterval = 2) -> Int32? {
        guard let output = exchange(socketPath: socketPath, lines: lines, idleTimeout: idleTimeout, isComplete: { received in
            replyCount(in: received).total >= lines.count
        }) else {
            return nil
        }
        let replies = replyCount(in: Data(output.utf8))
        return replies.returns >= lines.count && replies.errors == 0 ? 0 : 1
    }

    /// Sends human-monitor (HMP) lines, and waits for the prompt QEMU prints after the last one finishes.
    /// That prompt is what tells a `screendump` caller the file is written. Returns nil when the socket did
    /// not connect, 0 when every line finished, and 1 when the monitor went quiet or closed first (as it does
    /// after `quit`).
    public static func sendHMP(socketPath: String, lines: [String], idleTimeout: TimeInterval = 2) -> Int32? {
        // QEMU prints one prompt when the client connects and one after each command.
        let expectedPrompts = lines.count + 1
        guard let output = exchange(socketPath: socketPath, lines: lines, idleTimeout: idleTimeout, isComplete: { received in
            promptCount(in: received) >= expectedPrompts
        }) else {
            return nil
        }
        return promptCount(in: Data(output.utf8)) >= expectedPrompts ? 0 : 1
    }

    /// Sends `lines`, then reads until `isComplete` accepts what has arrived, the socket goes quiet for
    /// `idleTimeout` seconds, or QEMU closes it. Returns everything read, or nil when it could not connect.
    public static func exchange(
        socketPath: String,
        lines: [String],
        idleTimeout: TimeInterval,
        isComplete: (Data) -> Bool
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
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let idleMilliseconds = Int32(max(0.05, idleTimeout) * 1000)
        while !isComplete(received) {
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
        }
        return String(decoding: received, as: UTF8.self)
    }

    /// How many complete reply lines in `data` are a `return` and how many an `error`. The greeting and
    /// asynchronous events are neither.
    static func replyCount(in data: Data) -> (returns: Int, errors: Int, total: Int) {
        var returns = 0
        var errors = 0
        var remaining = data[...]
        // Only lines ended by a newline are complete; a reply still arriving is not counted yet.
        while let newline = remaining.firstIndex(of: UInt8(ascii: "\n")) {
            let line = remaining[remaining.startIndex..<newline]
            remaining = remaining[remaining.index(after: newline)...]
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                continue
            }
            if object["return"] != nil {
                returns += 1
            } else if object["error"] != nil {
                errors += 1
            }
        }
        return (returns, errors, returns + errors)
    }

    /// How many `(qemu) ` prompts the human monitor has printed in `data`.
    static func promptCount(in data: Data) -> Int {
        let prompt = Data("(qemu) ".utf8)
        var count = 0
        var searchRange = data.startIndex..<data.endIndex
        while let found = data.range(of: prompt, in: searchRange) {
            count += 1
            searchRange = found.upperBound..<data.endIndex
        }
        return count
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
