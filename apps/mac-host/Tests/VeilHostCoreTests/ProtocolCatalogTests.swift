import Foundation
import Testing

@testable import VeilHostCore

/// Checks the host's generated message types against `harness/protocol-fixtures`, the one set the agent and
/// the JavaScript harness check too.
@Suite("Protocol catalog")
struct ProtocolCatalogTests {
    @Test("Every fixture's type is a known message type")
    func everyFixtureTypeIsKnown() throws {
        let fixtures = try ProtocolFixtures.all()
        #expect(!fixtures.isEmpty)
        for url in fixtures {
            let envelope = try? JSONDecoder.veilProtocol.decode(ProtocolMessageEnvelope.self, from: Data(contentsOf: url))
            #expect(envelope != nil, "\(url.lastPathComponent) has a type MessageType does not list")
        }
    }

    @Test("Messages the guest sends on its own are never taken as replies")
    func unsolicitedMessagesAreSkipped() throws {
        for name in ["window.layout", "window.frame.unchanged", "clipboard.files.set.guest", "notification.received"] {
            #expect(URLSessionWebSocketTransport.isUnsolicitedEvent(try ProtocolFixtures.data(name)), "\(name)")
        }
        for name in ["window.created", "operation.ack", "agent.health.response"] {
            #expect(!URLSessionWebSocketTransport.isUnsolicitedEvent(try ProtocolFixtures.data(name)), "\(name)")
        }
    }

    @Test("An agent older than the minimum is refused; a newer one is served")
    func checksTheAgentVersion() async throws {
        let older = VeilHostClient(transport: HealthTransport(protocolVersion: VeilProtocol.minimumVersion - 1))
        await #expect(throws: VeilHostError.unsupportedAgentProtocol(agentVersion: VeilProtocol.minimumVersion - 1)) {
            _ = try await older.loadHealth()
        }

        let newer = VeilHostClient(transport: HealthTransport(protocolVersion: VeilProtocol.version + 1))
        #expect(try await newer.loadHealth().protocolVersion == VeilProtocol.version + 1)
    }
}

/// Answers every request with the `agent.health.response` fixture at the given protocol version.
private struct HealthTransport: HostTransport {
    let protocolVersion: Int

    func send(_ message: Data, expectedReplies: Int) async throws -> [Data] {
        var health = try JSONSerialization.jsonObject(with: ProtocolFixtures.data("agent.health.response")) as! [String: Any]
        health["protocolVersion"] = protocolVersion
        if let requestId = URLSessionWebSocketTransport.requestId(of: message) {
            health["requestId"] = requestId
        }
        return [try JSONSerialization.data(withJSONObject: health)]
    }
}

@Suite struct CursorShapeEventTests {
    @Test func decodesTheFixtureAndCallsUnknownNamesOther() throws {
        let data = try ProtocolFixtures.data("cursor.shape")
        let event = try JSONDecoder().decode(CursorShapeEvent.self, from: data)
        #expect(event.cursorShape == .ibeam)
        #expect(GuestCursorShape(wireName: "sparkles") == .other)
    }

    @Test func everyShapeTheAgentSendsIsKnown() {
        // The agent's list in CursorShapeStreamer.Shapes; kept equal by hand, checked here.
        let agentShapes = [
            "arrow", "ibeam", "wait", "appStarting", "crosshair", "hand", "resizeNS", "resizeEW",
            "resizeNWSE", "resizeNESW", "resizeAll", "notAllowed", "help", "upArrow", "other"
        ]
        #expect(Set(agentShapes) == Set(GuestCursorShape.allCases.map(\.rawValue)))
    }
}
