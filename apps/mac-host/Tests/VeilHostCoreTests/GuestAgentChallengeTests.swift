import Foundation
import Testing
@testable import VeilHostCore

@Suite("Windows agent challenge")
struct GuestAgentChallengeTests {
    private let key = Data(0 ..< 32)
    private let hostNonce = String(repeating: "11", count: 32)
    private let agentNonce = String(repeating: "22", count: 32)
    // The agent's tests check the same values (AgentChallengeTests), and docs/protocol.md lists them.
    private let agentProof = "c12f6683c088fd2a4bfbbce348d77ae6c280a2f65c423c78cab8e3da84ea31a2"
    private let hostProof = "056ee85a49da1caa1b5db05796e1c5330c01f7b75b1369a72b54cda663dc43c7"

    private func response(_ headers: [String: String]) throws -> HTTPURLResponse {
        try #require(HTTPURLResponse(
            url: URL(string: "ws://127.0.0.1:18444/")!,
            statusCode: 101,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ))
    }

    @Test("Proofs match the vector the agent is checked against")
    func proofsMatchTheSharedVector() {
        #expect(GuestAgentChallenge.agentProof(key: key, hostNonce: hostNonce, agentNonce: agentNonce) == agentProof)
        #expect(GuestAgentChallenge.hostProof(key: key, hostNonce: hostNonce, agentNonce: agentNonce) == hostProof)
        // Hex digits compare the same in either case.
        #expect(
            GuestAgentChallenge.hostProof(key: key, hostNonce: hostNonce.uppercased(), agentNonce: agentNonce)
                == hostProof
        )
    }

    @Test("The proof message is the protocol fixture")
    func proofMessageIsTheFixture() throws {
        let fixture = try ProtocolFixtures.data("auth.proof")
        let expected = try #require(JSONSerialization.jsonObject(with: fixture) as? NSDictionary)
        let message = GuestAgentChallenge.proofMessage(key: key, hostNonce: hostNonce, agentNonce: agentNonce)
        let actual = try #require(JSONSerialization.jsonObject(with: Data(message.utf8)) as? NSDictionary)
        #expect(actual == expected)
    }

    @Test("The handshake asks for the challenge and carries no secret")
    func requestCarriesNoSecret() {
        let request = GuestAgentChallenge.request(for: URL(string: "ws://127.0.0.1:18444/")!, hostNonce: hostNonce)
        #expect(request.value(forHTTPHeaderField: "X-Veil-Agent-Auth") == "challenge-v1")
        #expect(request.value(forHTTPHeaderField: "X-Veil-Host-Nonce") == hostNonce)
        #expect(request.value(forHTTPHeaderField: GuestAgentAccessToken.headerName) == nil)
        #expect(request.allHTTPHeaderFields?.count == 2)
    }

    @Test("Nonces are 64 hex digits and differ")
    func nonces() {
        let first = GuestAgentChallenge.newNonce()
        #expect(GuestAgentChallenge.isNonce(first))
        #expect(first != GuestAgentChallenge.newNonce())
        #expect(!GuestAgentChallenge.isNonce(String(first.dropLast())))
        #expect(!GuestAgentChallenge.isNonce(String(repeating: "zz", count: 32)))
        #expect(!GuestAgentChallenge.isNonce(nil))
    }

    @Test("Only an answer that proves the key for this nonce is taken")
    func takesOnlyAProvenAnswer() throws {
        let proven = try response([
            "X-Veil-Agent-Auth": "challenge-v1",
            "X-Veil-Agent-Nonce": agentNonce,
            "X-Veil-Agent-Proof": agentProof,
        ])
        #expect(GuestAgentChallenge.offersChallenge(proven))
        #expect(GuestAgentChallenge.provenAgentNonce(in: proven, key: key, hostNonce: hostNonce) == agentNonce)

        // Recorded from another handshake: the host's nonce differs.
        #expect(GuestAgentChallenge.provenAgentNonce(in: proven, key: key, hostNonce: agentNonce) == nil)
        // Another key.
        #expect(GuestAgentChallenge.provenAgentNonce(in: proven, key: Data(1 ... 32), hostNonce: hostNonce) == nil)
        // The host's own proof handed back.
        let reflected = try response([
            "X-Veil-Agent-Auth": "challenge-v1",
            "X-Veil-Agent-Nonce": agentNonce,
            "X-Veil-Agent-Proof": hostProof,
        ])
        #expect(GuestAgentChallenge.provenAgentNonce(in: reflected, key: key, hostNonce: hostNonce) == nil)
        // No proof, and a proof that is not hex.
        let unproven = try response(["X-Veil-Agent-Auth": "challenge-v1", "X-Veil-Agent-Nonce": agentNonce])
        #expect(GuestAgentChallenge.provenAgentNonce(in: unproven, key: key, hostNonce: hostNonce) == nil)
        let malformed = try response([
            "X-Veil-Agent-Auth": "challenge-v1",
            "X-Veil-Agent-Nonce": agentNonce,
            "X-Veil-Agent-Proof": String(repeating: "zz", count: 32),
        ])
        #expect(GuestAgentChallenge.provenAgentNonce(in: malformed, key: key, hostNonce: hostNonce) == nil)
    }

    @Test("An answer without the header is an agent from before the challenge")
    func recognisesAnOlderAgent() throws {
        #expect(!GuestAgentChallenge.offersChallenge(try response([:])))
        #expect(!GuestAgentChallenge.offersChallenge(try response(["X-Veil-Agent-Auth": "challenge-v2"])))
        #expect(!GuestAgentChallenge.offersChallenge(nil))
    }

    @Test("A key file holds the OEM string with 64 hex digits")
    func loadsAKeyFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-key-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("agent-key.smbios")

        #expect(GuestAgentChallenge.loadKey(fileURL: file) == nil)
        try Data((GuestAgentChallenge.oemStringPrefix + GuestAgentChallenge.hex(key)).utf8).write(to: file)
        #expect(GuestAgentChallenge.loadKey(fileURL: file) == key)
        try Data((GuestAgentChallenge.oemStringPrefix + "abcd").utf8).write(to: file)
        #expect(GuestAgentChallenge.loadKey(fileURL: file) == nil)
        try Data((GuestAgentAccessToken.oemStringPrefix + GuestAgentChallenge.hex(key)).utf8).write(to: file)
        #expect(GuestAgentChallenge.loadKey(fileURL: file) == nil)
    }
}
