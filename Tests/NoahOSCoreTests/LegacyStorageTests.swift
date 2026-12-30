import Testing
import Foundation
@testable import NoahOSCore

@Suite struct LegacyStorageTests {
    private func suite() -> UserDefaults {
        let name = "LegacyStorageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func caches() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LegacyStorageTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aFolderChosenBeforeTheRenameStaysChosen() throws {
        let defaults = suite(), dir = try caches()
        defaults.set(Data([1, 2, 3]), forKey: "vaultBookmark")
        defaults.set(Data([4, 5]), forKey: "vaultBookmark.readWrite")
        LegacyStorage.migrate(defaults: defaults, caches: dir)
        #expect(defaults.data(forKey: "workspaceBookmark") == Data([1, 2, 3]))
        #expect(defaults.data(forKey: "workspaceBookmark.readWrite") == Data([4, 5]))
        #expect(defaults.object(forKey: "vaultBookmark") == nil && defaults.object(forKey: "vaultBookmark.readWrite") == nil)
        LegacyStorage.migrate(defaults: defaults, caches: dir)      // again: nothing changes
        #expect(defaults.data(forKey: "workspaceBookmark.readWrite") == Data([4, 5]))
    }

    @Test func aChoiceAlreadyMadeUnderTheNewNameIsNeverWrittenOver() throws {
        let defaults = suite(), dir = try caches()
        defaults.set(Data([9]), forKey: "workspaceBookmark")
        defaults.set(Data([1]), forKey: "vaultBookmark")
        LegacyStorage.migrate(defaults: defaults, caches: dir)
        #expect(defaults.data(forKey: "workspaceBookmark") == Data([9]))
    }

    @Test func theLastScansFolderIsMovedAndNotOverANewOne() throws {
        let dir = try caches(), defaults = suite()
        let old = dir.appendingPathComponent("VaultSnapshots"), new = dir.appendingPathComponent(WorkspaceSnapshot.directoryName)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data([7]).write(to: old.appendingPathComponent("scan"))
        LegacyStorage.migrate(defaults: defaults, caches: dir)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(try Data(contentsOf: new.appendingPathComponent("scan")) == Data([7]))
        // a new folder that is there is left, and so is the old one beside it
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        LegacyStorage.migrate(defaults: defaults, caches: dir)
        #expect(FileManager.default.fileExists(atPath: old.path))
        #expect(try Data(contentsOf: new.appendingPathComponent("scan")) == Data([7]))
    }
}
