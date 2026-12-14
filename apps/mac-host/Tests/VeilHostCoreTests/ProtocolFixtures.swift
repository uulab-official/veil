import Foundation

/// The protocol fixtures in `harness/protocol-fixtures`, the one set the host, the agent, and the JavaScript
/// harness all check. The host kept its own copies once, and they drifted from the originals.
enum ProtocolFixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // VeilHostCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // mac-host
        .deletingLastPathComponent() // apps
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("harness/protocol-fixtures", isDirectory: true)

    static func url(_ name: String) -> URL {
        directory.appendingPathComponent("\(name).json")
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: url(name))
    }

    static func all() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
