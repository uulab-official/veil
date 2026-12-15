import Foundation
import Testing
@testable import VeilHostCore

@Suite struct ProofArtifactScannerTests {
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000_000)
    }

    private func makeDiagnostics() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("proof-scanner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Printer Proof", isDirectory: true),
            withIntermediateDirectories: true
        )
        return root
    }

    /// Rewrites the file's bytes without replacing it, which leaves its folder's modification date alone.
    private func rewriteInPlace(_ url: URL, status: String) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(#"{"status":"\#(status)"}"#.utf8))
    }

    @Test func reusesAScanUntilAFolderChangesOrItAges() throws {
        let diagnostics = try makeDiagnostics()
        defer { try? FileManager.default.removeItem(at: diagnostics) }
        let proof = diagnostics.appendingPathComponent("Printer Proof/printer-bridge-proof.json")
        try Data(#"{"status":"first"}"#.utf8).write(to: proof)

        let clock = Clock()
        let scanner = ProofArtifactScanner(now: { clock.now })
        #expect(scanner.status(diagnosticsDirectory: diagnostics).latestPrinterBridgeProofStatus == "first")

        try rewriteInPlace(proof, status: "second")
        clock.now += 1
        #expect(scanner.status(diagnosticsDirectory: diagnostics).latestPrinterBridgeProofStatus == "first")

        clock.now += ProofArtifactScanner.maximumAge
        #expect(scanner.status(diagnosticsDirectory: diagnostics).latestPrinterBridgeProofStatus == "second")
    }

    @Test func aNewFileInAFolderIsSeenAtOnce() throws {
        let diagnostics = try makeDiagnostics()
        defer { try? FileManager.default.removeItem(at: diagnostics) }
        let clock = Clock()
        let scanner = ProofArtifactScanner(now: { clock.now })
        #expect(scanner.status(diagnosticsDirectory: diagnostics).latestPrinterBridgeProofPath == nil)

        // A folder's modification date can be coarser than the clock on some volumes; step past it.
        let folder = diagnostics.appendingPathComponent("Printer Proof", isDirectory: true)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: folder.path)
        _ = scanner.status(diagnosticsDirectory: diagnostics)
        try Data(#"{"status":"saved"}"#.utf8).write(to: folder.appendingPathComponent("printer-bridge-proof.json"))

        #expect(scanner.status(diagnosticsDirectory: diagnostics).latestPrinterBridgeProofStatus == "saved")
    }

    @Test func aFolderCreatedAfterTheFirstScanIsSeen() throws {
        let diagnostics = try makeDiagnostics()
        defer { try? FileManager.default.removeItem(at: diagnostics) }
        let clock = Clock()
        let scanner = ProofArtifactScanner(now: { clock.now })
        #expect(scanner.status(diagnosticsDirectory: diagnostics).latestNotificationProofPath == nil)

        let folder = diagnostics.appendingPathComponent("Notification Proof", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"status":"received"}"#.utf8).write(to: folder.appendingPathComponent("notification-proof-1.json"))

        #expect(scanner.status(diagnosticsDirectory: diagnostics).latestNotificationProofStatus == "received")
    }
}
