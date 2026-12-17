import Foundation
import Testing
@testable import VeilHostCore

@Suite("Host folder share policy")
struct HostFolderSharePolicyTests {
    private let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)

    private func refusal(_ path: String) -> HostFolderSharePolicy.Refusal? {
        HostFolderSharePolicy.refusal(for: URL(fileURLWithPath: path, isDirectory: true), home: home)
    }

    @Test("ordinary folders in the home folder and on other volumes can be shared")
    func allowsOrdinaryFolders() {
        #expect(refusal("/Users/someone/Documents") == nil)
        #expect(refusal("/Users/someone/Desktop/Work") == nil)
        #expect(refusal("/Users/someone/Downloads/") == nil)
        #expect(refusal("/Users/someone/Projects/veil") == nil)
        #expect(refusal("/Volumes/External/Shared") == nil)
        #expect(refusal("/Users/Shared") == nil)
        #expect(refusal("/private/tmp/veil-share") == nil)
        #expect(refusal("/private/var/folders/ab/cd/T/veil-share") == nil)
    }

    @Test("the home folder and anything that contains it is refused")
    func refusesTheHomeFolderAndItsParents() {
        #expect(refusal("/Users/someone") == .homeFolder)
        #expect(refusal("/Users/someone/") == .homeFolder)
        #expect(refusal("/Users") == .containsHomeFolder)
        #expect(refusal("/") == .containsHomeFolder)
        #expect(refusal("/Volumes") == .containsHomeFolder)
    }

    @Test("Library and hidden folders in the home folder are refused, at any depth")
    func refusesLibraryAndHiddenFolders() {
        #expect(refusal("/Users/someone/Library") == .library)
        #expect(refusal("/Users/someone/Library/LaunchAgents") == .library)
        #expect(refusal("/Users/someone/.ssh") == .hiddenHomeFolder)
        #expect(refusal("/Users/someone/.config/fish") == .hiddenHomeFolder)
        // Only the first component under the home folder decides: a hidden folder inside a project is fine.
        #expect(refusal("/Users/someone/Projects/veil/.build") == nil)
        // A name that merely starts like the home folder is another folder.
        #expect(refusal("/Users/someone-else/Library") == nil)
    }

    @Test("folders macOS and its apps run from are refused")
    func refusesSystemFolders() {
        #expect(refusal("/System/Library") == .systemFolder)
        #expect(refusal("/Library/LaunchDaemons") == .systemFolder)
        #expect(refusal("/Applications") == .systemFolder)
        #expect(refusal("/usr/local/bin") == .systemFolder)
        #expect(refusal("/opt/homebrew") == .systemFolder)
        #expect(refusal("/private/etc") == .systemFolder)
        #expect(refusal("/private/var/db") == .systemFolder)
    }

    @Test("a symlink is judged by where it leads")
    func resolvesSymlinks() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("veil-share-policy-\(UUID().uuidString)", isDirectory: true)
        let realHome = base.appendingPathComponent("home", isDirectory: true)
        let library = realHome.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let homeLink = base.appendingPathComponent("link-to-home")
        let libraryLink = realHome.appendingPathComponent("Documents-looking-link")
        try FileManager.default.createSymbolicLink(at: homeLink, withDestinationURL: realHome)
        try FileManager.default.createSymbolicLink(at: libraryLink, withDestinationURL: library)

        // A folder that exists in the temporary directory, however its path is spelled once resolved.
        #expect(HostFolderSharePolicy.refusal(for: base, home: home) == nil)
        #expect(refusal("/tmp/veil-share") == nil)
        #expect(refusal("/var/db") == .systemFolder)
        #expect(HostFolderSharePolicy.refusal(for: homeLink, home: realHome) == .homeFolder)
        #expect(HostFolderSharePolicy.refusal(for: libraryLink, home: realHome) == .library)
        #expect(HostFolderSharePolicy.refusal(for: realHome.appendingPathComponent("Documents"), home: realHome) == nil)
    }
}
