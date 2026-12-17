import Foundation
import Testing
@testable import VeilHostCore

@Suite("Windows agent token")
struct GuestAgentAccessTokenTests {
    @Test("A file that is not a token is not read as one")
    func rejectsOtherContents() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-token-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("agent-token.smbios")

        #expect(GuestAgentAccessToken.load(fileURL: file) == nil)
        try Data("org.uulab.veil.agent-token=short".utf8).write(to: file)
        #expect(GuestAgentAccessToken.load(fileURL: file) == nil)
        let token = String(repeating: "ab", count: 32)
        try Data(("org.uulab.veil.agent-token=" + token).utf8).write(to: file)
        #expect(GuestAgentAccessToken.load(fileURL: file) == token)
    }

    @Test("QEMU gets the file's path, with commas doubled, never the token")
    func smbiosArgumentsUseThePath() throws {
        let file = URL(fileURLWithPath: "/Users/a/Library/Application Support/Veil/Agent Access, x/agent-token.smbios")
        #expect(GuestAgentAccessToken.smbiosArguments(fileURL: file) == [
            "-smbios", "type=11,path=/Users/a/Library/Application Support/Veil/Agent Access,, x/agent-token.smbios",
        ])
    }

    @Test("Connections carry the token in their header")
    func requestCarriesToken() {
        let url = URL(string: "ws://127.0.0.1:18444/")!
        #expect(GuestAgentAccessToken.request(for: url, token: "abc").value(forHTTPHeaderField: "X-Veil-Agent-Token") == "abc")
        #expect(GuestAgentAccessToken.request(for: url, token: nil).value(forHTTPHeaderField: "X-Veil-Agent-Token") == nil)
    }
}

@Suite("Windows agent secrets, one set per boot")
struct GuestAgentAccessStoreTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-access-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Agent Access, test", isDirectory: true)
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func pendingBoots(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("boot-") }
    }

    /// The paths QEMU is given, read back from its arguments.
    private func files(in arguments: [String]) -> [URL] {
        arguments.filter { $0.hasPrefix("type=11,path=") }
            .map { URL(fileURLWithPath: String($0.dropFirst("type=11,path=".count)).replacingOccurrences(of: ",,", with: ",")) }
    }

    @Test("A prepared boot is owner-only and is not yet what connections use")
    func preparesWithoutCommitting() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

        let boot = try GuestAgentAccessStore.prepareBoot(directory: directory)

        #expect(GuestAgentAccessStore.load(directory: directory) == nil)
        #expect(boot.smbiosArguments.count == 4)
        #expect(boot.smbiosArguments[0] == "-smbios" && boot.smbiosArguments[2] == "-smbios")
        let given = files(in: boot.smbiosArguments)
        #expect(given.map(\.lastPathComponent) == ["agent-token.smbios", "agent-key.smbios"])
        let token = try #require(GuestAgentAccessToken.load(fileURL: given[0]))
        let key = try #require(GuestAgentChallenge.loadKey(fileURL: given[1]))
        #expect(token.count == 64)
        #expect(key.count == 32)
        // QEMU puts a file's bytes into the OEM string as they are: no newline.
        #expect(try String(contentsOf: given[1], encoding: .utf8) == GuestAgentChallenge.oemStringPrefix + GuestAgentChallenge.hex(key))
        // No secret is in the arguments, which other accounts can list.
        #expect(!boot.smbiosArguments.contains { $0.contains(token) || $0.contains(GuestAgentChallenge.hex(key)) })
        #expect(try mode(directory) == 0o700)
        #expect(try mode(given[0].deletingLastPathComponent()) == 0o700)
        #expect(try mode(given[0]) == 0o600)
        #expect(try mode(given[1]) == 0o600)
    }

    @Test("Committing a boot makes its secrets the ones connections use, at once")
    func commits() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(GuestAgentAccessStore.current(directory: directory, now: now) == nil)

        let boot = try GuestAgentAccessStore.prepareBoot(directory: directory)
        let given = files(in: boot.smbiosArguments)
        try boot.commit()

        let access = try #require(GuestAgentAccessStore.load(directory: directory))
        #expect(access.token == GuestAgentAccessToken.load(fileURL: given[0]))
        #expect(access.key == GuestAgentChallenge.loadKey(fileURL: given[1]))
        // Not held back by the two seconds an answer is otherwise reused for.
        #expect(GuestAgentAccessStore.current(directory: directory, now: now.addingTimeInterval(0.5)) == access)
        #expect(try mode(directory.appendingPathComponent("agent-key.smbios")) == 0o600)
        #expect(try mode(directory.appendingPathComponent("agent-token.smbios")) == 0o600)
        // A QEMU that is slow to start may not have read its files yet.
        #expect(FileManager.default.fileExists(atPath: given[0].path))
    }

    @Test("Every boot gets new secrets, and a start that failed changes nothing")
    func rotatesPerBoot() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let first = try GuestAgentAccessStore.prepareBoot(directory: directory)
        try first.commit()
        let running = try #require(GuestAgentAccessStore.load(directory: directory))

        let failed = try GuestAgentAccessStore.prepareBoot(directory: directory)
        let failedFiles = files(in: failed.smbiosArguments)
        failed.discard()
        #expect(GuestAgentAccessStore.load(directory: directory) == running)
        #expect(!FileManager.default.fileExists(atPath: failedFiles[0].deletingLastPathComponent().path))

        let second = try GuestAgentAccessStore.prepareBoot(directory: directory)
        try second.commit()
        let next = try #require(GuestAgentAccessStore.load(directory: directory))
        #expect(next.token != running.token)
        #expect(next.key != running.key)
    }

    @Test("What the agent proved is remembered for that boot's key only")
    func provenEndsWithTheBoot() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try GuestAgentAccessStore.prepareBoot(directory: directory).commit()
        let key = try #require(GuestAgentAccessStore.load(directory: directory)?.key)

        #expect(!GuestAgentAccessStore.agentHasProven(key, directory: directory))
        GuestAgentAccessStore.recordAgentProved(key, directory: directory)
        #expect(GuestAgentAccessStore.agentHasProven(key, directory: directory))
        let record = directory.appendingPathComponent("agent-proven")
        #expect(try mode(record) == 0o600)
        // The record names the key without holding it.
        #expect(try !String(contentsOf: record, encoding: .utf8).contains(GuestAgentChallenge.hex(key)))

        try GuestAgentAccessStore.prepareBoot(directory: directory).commit()
        let nextKey = try #require(GuestAgentAccessStore.load(directory: directory)?.key)
        #expect(!GuestAgentAccessStore.agentHasProven(nextKey, directory: directory))
        #expect(!GuestAgentAccessStore.agentHasProven(key, directory: directory))
    }

    @Test("A folder from before the challenge holds only the token")
    func readsAnOlderFolder() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let token = String(repeating: "cd", count: 32)
        try Data((GuestAgentAccessToken.oemStringPrefix + token).utf8)
            .write(to: directory.appendingPathComponent("agent-token.smbios"))

        #expect(GuestAgentAccessStore.load(directory: directory) == GuestAgentAccess(token: token, key: nil))
    }

    @Test("A prepared boot that was never settled is cleared away later, not at once")
    func clearsAbandonedBoots() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let start = Date()
        _ = try GuestAgentAccessStore.prepareBoot(directory: directory, now: start)

        _ = try GuestAgentAccessStore.prepareBoot(directory: directory, now: start.addingTimeInterval(60))
        #expect(try pendingBoots(in: directory).count == 2)

        _ = try GuestAgentAccessStore.prepareBoot(directory: directory, now: start.addingTimeInterval(2 * 60 * 60))
        #expect(try pendingBoots(in: directory).count == 1)
    }
}
