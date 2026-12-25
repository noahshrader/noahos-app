import Testing
import Foundation
@testable import NoahOSCore

/// The Mac's application of what AI tools added in the cloud, over invented notes in a scratch vault (never the person's own).
@Suite struct CloudContributionTests {
    /// A cloud that offers the operations it is given and records every acknowledgement.
    final class Cloud: CloudTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var queue: [CloudOperation] = []
        private var _acks: [CloudAcknowledgement] = []
        var failAcks = false
        var acks: [CloudAcknowledgement] { lock.withLock { _acks } }
        func offer(_ ops: CloudOperation...) { lock.withLock { queue = ops } }
        func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
            switch operation {
            case "pending": return (200, try JSONEncoder().encode(CloudPendingAnswer(ops: lock.withLock { queue })))
            case "ack":
                if failAcks { throw CloudError(message: "offline") }
                let ack = try JSONDecoder().decode(CloudAcknowledgement.self, from: body)
                lock.withLock { _acks.append(ack); queue.removeAll { $0.id == ack.id && ack.state != "retry" } }
                return (200, Data(#"{"ok":true}"#.utf8))
            default: return (404, Data())
            }
        }
    }

    static let created = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -60))
    static let text = "---\nsource: \"Claude\"\ncontributed: 2026-12-11T09:30\ncontribution_id: \"k\"\nconnection: \"ChatGPT\"\n---\n\nSlept badly twice.\n"

    private func op(_ id: String = "k", kind: String = "create", path: String = "AI/Inbox/Sleep review.md", title: String? = "Sleep review", folder: String? = "AI/Inbox",
                    text: String? = CloudContributionTests.text, section: String? = nil, expectedSha: String? = nil, expectBodySha: String? = nil) -> CloudOperation {
        CloudOperation(id: id, tool: kind == "append" ? "append_to_note" : "create_note", kind: kind, source: "Claude", connection: "ChatGPT", path: path, title: kind == "create" ? title : nil,
                       folder: kind == "create" ? folder : nil, text: kind == "append" ? nil : text, section: section, expectedSha: expectedSha, expectBodySha: expectBodySha,
                       bodySha: MCPToolbox.bodyHash(text ?? ""), createdAt: Self.created, attempts: 0)
    }

    private func input(_ vault: ScratchVault, _ edit: (inout MCPSettings) -> Void = { _ in }) -> CloudContributionApplier.Input {
        var s = MCPSettings(); edit(&s)
        return .init(root: vault.root, settings: s)
    }

    private func read(_ vault: ScratchVault, _ path: String) -> String? {
        NoteWriter.read(vault.root.appendingPathComponent(path)).flatMap { String(data: $0.data, encoding: .utf8) }
    }

    private func run(_ cloud: Cloud, _ input: CloudContributionApplier.Input) async throws -> CloudContributionApplier.Report {
        try await CloudContributionApplier(transport: cloud).run(input)
    }

    @Test func aNewNoteIsWrittenAsTheCloudRenderedItAndTheLedgerKnowsIt() async throws {
        let vault = ScratchVault()
        let cloud = Cloud(); cloud.offer(op())
        let report = try await run(cloud, input(vault))
        #expect(report.applied == 1 && report.total == 1)
        #expect(read(vault, "AI/Inbox/Sleep review.md") == Self.text)
        let ack = try #require(cloud.acks.first)
        #expect(ack.state == "applied" && ack.path == "AI/Inbox/Sleep review.md" && ack.sha == DiskState.hash(Data(Self.text.utf8)) && ack.bodySha == MCPToolbox.bodyHash(Self.text))
        let ledger = try MCPLedgerFile.load(in: vault.root)
        #expect(ledger.entries["k"]?.path == "AI/Inbox/Sleep review.md" && ledger.entries["k"]?.sha == MCPToolbox.bodyHash(Self.text) && ledger.entries["k"]?.tool == "create_note")
    }

    @Test func aNameThatIsTakenBecomesNameTwoAndTheAcknowledgementSaysSo() async throws {
        let vault = ScratchVault()
        vault.write("AI/Inbox/Sleep review.md", "The person's own note.\n")
        let cloud = Cloud(); cloud.offer(op())
        _ = try await run(cloud, input(vault))
        #expect(read(vault, "AI/Inbox/Sleep review.md") == "The person's own note.\n")
        #expect(read(vault, "AI/Inbox/Sleep review 2.md") == Self.text)
        #expect(cloud.acks.first?.path == "AI/Inbox/Sleep review 2.md")
    }

    @Test func aCrashBetweenWritingAndAcknowledgingWritesNothingTwice() async throws {
        let vault = ScratchVault()
        let cloud = Cloud(); cloud.offer(op()); cloud.failAcks = true
        await #expect(throws: CloudError.self) { _ = try await self.run(cloud, self.input(vault)) }      // written, the acknowledgement was lost
        #expect(read(vault, "AI/Inbox/Sleep review.md") == Self.text)
        cloud.failAcks = false
        let report = try await run(cloud, input(vault))      // offered again
        #expect(report.applied == 1)
        #expect(cloud.acks.first?.state == "applied" && cloud.acks.first?.path == "AI/Inbox/Sleep review.md")
        #expect(read(vault, "AI/Inbox/Sleep review 2.md") == nil)      // not a second note
    }

    @Test func aNoteWrittenByARunThatStoppedBeforeItsLedgerEntryIsNotMadeAgain() async throws {
        let vault = ScratchVault()
        vault.write("AI/Inbox/Sleep review.md", Self.text)      // written, then the app stopped: no ledger entry, no acknowledgement
        let cloud = Cloud(); cloud.offer(op())
        let report = try await run(cloud, input(vault))
        #expect(report.applied == 1)
        #expect(read(vault, "AI/Inbox/Sleep review 2.md") == nil)
        #expect(cloud.acks.first?.state == "applied" && cloud.acks.first?.path == "AI/Inbox/Sleep review.md")
        #expect(try MCPLedgerFile.load(in: vault.root).entries["k"]?.path == "AI/Inbox/Sleep review.md")
    }

    @Test func anOldContributionCannotBringBackANoteThePersonDeleted() async throws {
        let vault = ScratchVault()
        // The ledger remembers an earlier create (its note was deleted since): the cloud, which did not know the id, offers it again.
        _ = try MCPLedgerFile.update(in: vault.root) { $0.record("k", .init(path: "AI/Inbox/Sleep review.md", sha: MCPToolbox.bodyHash(Self.text), at: Date(timeIntervalSinceNow: -86_400), source: "Claude", tool: "create_note")) }
        let cloud = Cloud(); cloud.offer(op())
        let report = try await run(cloud, input(vault))
        #expect(report.skipped == 1 && report.applied == 0)
        #expect(cloud.acks.first?.state == "skipped_duplicate")
        #expect(read(vault, "AI/Inbox/Sleep review.md") == nil && read(vault, "AI/Inbox/Sleep review 2.md") == nil)
        // The same for an addition whose note was deleted, and for a replacement of a deleted note.
        let more = Cloud(); more.offer(op("ap", kind: "append", path: "Areas/Gone.md", section: "## Note from Claude, 2026-12-11\n\nHi.\n"), op("rp", kind: "replace", path: "AI/Inbox/Gone.md", expectBodySha: "x"))
        let again = try await run(more, input(vault))
        #expect(again.failed == 2 && again.applied == 0)
        #expect(read(vault, "Areas/Gone.md") == nil && read(vault, "AI/Inbox/Gone.md") == nil)      // nothing is made for a note that is not there
    }

    @Test func whatWasAddedToANoteMadeUnderAnotherNameGoesToThatNote() async throws {
        let vault = ScratchVault()
        vault.write("AI/Inbox/Sleep review.md", "The person's own note, from the phone.\n")
        let section = "## Note from Claude, 2026-12-11\n\nAnd once more.\n"
        let cloud = Cloud(); cloud.offer(op(), op("ap", kind: "append", path: "AI/Inbox/Sleep review.md", section: section))
        _ = try await run(cloud, input(vault))
        #expect(read(vault, "AI/Inbox/Sleep review.md") == "The person's own note, from the phone.\n")
        #expect(read(vault, "AI/Inbox/Sleep review 2.md") == Self.text + "\n" + section)
        #expect(cloud.acks.map(\.path) == ["AI/Inbox/Sleep review 2.md", "AI/Inbox/Sleep review 2.md"])
    }

    @Test func anAdditionIsNotLedOutOfTheVaultByALink() async throws {
        let vault = ScratchVault(), outside = ScratchVault()
        outside.write("Elsewhere.md", "Not in the vault.\n")
        try FileManager.default.createSymbolicLink(at: vault.root.appendingPathComponent("Linked"), withDestinationURL: outside.root)
        let cloud = Cloud(); cloud.offer(op("ap", kind: "append", path: "Linked/Elsewhere.md", section: "## Note from Claude, 2026-12-11\n\nHi.\n"))
        let report = try await run(cloud, input(vault))
        #expect(report.failed == 1)
        #expect(read(outside, "Elsewhere.md") == "Not in the vault.\n")
    }

    @Test func anIdTheVaultAlreadyHasIsNotWrittenAgain() async throws {
        let vault = ScratchVault()
        vault.write("Areas/Old.md", "old")
        try MCPLedgerFile.update(in: vault.root) { $0.record("k", .init(path: "Areas/Old.md", sha: "x", at: Date(timeIntervalSince1970: 1_700_000_000), source: "ChatGPT", tool: "create_note")) }
        let cloud = Cloud(); cloud.offer(op())
        let report = try await run(cloud, input(vault))
        #expect(report.skipped == 1 && cloud.acks.first?.state == "skipped_duplicate")
        #expect(read(vault, "AI/Inbox/Sleep review.md") == nil)
    }

    @Test func aPermissionChangedWhileTheMacWasOffIsHonored() async throws {
        let vault = ScratchVault()
        let cloud = Cloud(); cloud.offer(op(folder: "Areas"))
        // Now the tools may write only in Projects (and the inbox).
        let report = try await run(cloud, input(vault) { $0.writeAll = false; $0.readAll = true; $0.writeFolders = ["Projects"] })
        #expect(report.failed == 1 && cloud.acks.first?.state == "failed" && cloud.acks.first?.error?.contains("no longer a folder") == true)
        #expect(read(vault, "Areas/Sleep review.md") == nil)
        // A folder still allowed is written, spelled as the setting spells it.
        cloud.offer(op("j", folder: "projects/Alpha"))
        _ = try await run(cloud, input(vault) { $0.writeAll = false; $0.readAll = true; $0.writeFolders = ["Projects"] })
        #expect(read(vault, "Projects/Alpha/Sleep review.md") == Self.text)
    }

    @Test func aTitleNoNoteCanHaveFailsAndAHiddenFolderIsRefused() async throws {
        let vault = ScratchVault()
        let cloud = Cloud(); cloud.offer(op(title: "a/b"))
        _ = try await run(cloud, input(vault))
        #expect(cloud.acks.last?.state == "failed")
        cloud.offer(op("h", folder: ".noahos"))
        _ = try await run(cloud, input(vault))
        #expect(cloud.acks.last?.state == "failed" && read(vault, ".noahos/Sleep review.md") == nil)
    }

    @Test func aSectionIsAddedAtTheEndAndNothingBeforeItChanges() async throws {
        let vault = ScratchVault()
        vault.write("Areas/Garden.md", "Tomatoes.\n")
        let section = "## Next Step from Claude, 2026-12-11\n\nWater daily.\n"
        let cloud = Cloud(); cloud.offer(op("ap", kind: "append", path: "Areas/Garden.md", text: nil, section: section, expectedSha: DiskState.hash(Data("Tomatoes.\n".utf8))))
        let report = try await run(cloud, input(vault))
        #expect(report.applied == 1)
        #expect(read(vault, "Areas/Garden.md") == "Tomatoes.\n\n" + section)
        #expect(cloud.acks.first?.sha == DiskState.hash(Data(("Tomatoes.\n\n" + section).utf8)))
        #expect(try MCPLedgerFile.load(in: vault.root).entries["ap"]?.tool == "append_to_note")
        // Offered again (the acknowledgement was lost): not added twice.
        cloud.offer(op("ap", kind: "append", path: "Areas/Garden.md", text: nil, section: section))
        _ = try await run(cloud, input(vault))
        #expect(read(vault, "Areas/Garden.md") == "Tomatoes.\n\n" + section)
        #expect(cloud.acks.last?.state == "applied")
    }

    @Test func aSectionIsNotAddedToANoteThatChangedAfterTheAIReadItButCanBeAddedOnRetry() async throws {
        let vault = ScratchVault()
        vault.write("Areas/Garden.md", "Tomatoes, and the person's new line.\n")
        let section = "## Note from Claude, 2026-12-11\n\nWater daily.\n"
        let cloud = Cloud(); cloud.offer(op("ap", kind: "append", path: "Areas/Garden.md", text: nil, section: section, expectedSha: DiskState.hash(Data("Tomatoes.\n".utf8))))
        let report = try await run(cloud, input(vault))
        #expect(report.skipped == 1 && cloud.acks.first?.state == "skipped_edited")
        #expect(read(vault, "Areas/Garden.md") == "Tomatoes, and the person's new line.\n")
        // Retry, as Settings does, leaves out the version the AI had read.
        cloud.offer(op("ap2", kind: "append", path: "Areas/Garden.md", text: nil, section: section, expectedSha: nil))
        _ = try await run(cloud, input(vault))
        #expect(read(vault, "Areas/Garden.md")?.hasSuffix(section) == true)
    }

    @Test func anAdditionThatCannotBeMadeEndsInTheRightState() async throws {
        let vault = ScratchVault()
        vault.write("Areas/Garden.md", "Tomatoes.\n\n## Note from Claude, 2026-12-11\n\nWater daily.\n")
        vault.write("Windows.md", "line one\r\nline two\r\n")
        let section = "## Note from Claude, 2026-12-11\n\nWater daily.\n"
        func add(_ id: String, _ path: String) async throws -> String? {
            let cloud = Cloud(); cloud.offer(op(id, kind: "append", path: path, text: nil, section: section))
            _ = try await run(cloud, input(vault) { $0.writeAll = false; $0.readAll = true; $0.writeFolders = ["Areas"] })
            return cloud.acks.last?.state
        }
        #expect(try await add("a", "Areas/Garden.md") == "skipped_duplicate")      // the text is already there
        #expect(try await add("b", "Areas/Gone.md") == "failed")                   // the note is gone
        #expect(try await add("c", "Windows.md") == "failed")                      // not writable at all for the tools
        vault.write("Areas/Windows.md", "line one\r\nline two\r\n")
        #expect(try await add("d", "Areas/Windows.md") == "failed")                // not editable as text
        #expect(read(vault, "Areas/Windows.md") == "line one\r\nline two\r\n")
        let folder = vault.root.appendingPathComponent("Areas")
        try Data().write(to: folder.appendingPathComponent(".Away.md.icloud"))
        #expect(try await add("e", "Areas/Away.md") == "retry")                   // an iCloud file not downloaded: tried again later
    }

    @Test func theAIsOwnTextIsReplacedOnlyWhileThePersonHasNotEditedIt() async throws {
        let vault = ScratchVault()
        let first = Self.text
        let second = first.replacingOccurrences(of: "Slept badly twice.", with: "Slept badly three times.")
        vault.write("AI/Inbox/Sleep review.md", first)
        let cloud = Cloud(); cloud.offer(op(kind: "replace", text: second, expectBodySha: MCPToolbox.bodyHash(first)))
        _ = try await run(cloud, input(vault))
        #expect(read(vault, "AI/Inbox/Sleep review.md") == second)
        #expect(cloud.acks.last?.state == "applied" && cloud.acks.last?.bodySha == MCPToolbox.bodyHash(second))
        #expect(try MCPLedgerFile.load(in: vault.root).entries["k"]?.sha == MCPToolbox.bodyHash(second))
        // Offered again after a lost acknowledgement: it is already there.
        _ = try await run(cloud, input(vault))
        #expect(cloud.acks.last?.state == "applied")

        // The person edits the text: their edit wins.
        let third = second.replacingOccurrences(of: "three times", with: "four times")
        vault.write("AI/Inbox/Sleep review.md", second + "\nThe person's own line.\n")
        cloud.offer(op("k2", kind: "replace", text: third, expectBodySha: MCPToolbox.bodyHash(second)))
        _ = try await run(cloud, input(vault))
        #expect(cloud.acks.last?.state == "skipped_edited")
        #expect(read(vault, "AI/Inbox/Sleep review.md") == second + "\nThe person's own line.\n")
    }

    @Test func anEditToOnlyThePropertiesDoesNotStopAReplacement() async throws {
        let vault = ScratchVault()
        let first = Self.text
        let second = first.replacingOccurrences(of: "Slept badly twice.", with: "Slept badly three times.")
        vault.write("AI/Inbox/Sleep review.md", first.replacingOccurrences(of: "source:", with: "reviewed: yes\nsource:"))
        let cloud = Cloud(); cloud.offer(op(kind: "replace", text: second, expectBodySha: MCPToolbox.bodyHash(first)))
        _ = try await run(cloud, input(vault))
        #expect(cloud.acks.last?.state == "applied" && read(vault, "AI/Inbox/Sleep review.md") == second)
    }

    @Test func anOperationTheMacDoesNotKnowFails() async throws {
        let vault = ScratchVault()
        let cloud = Cloud(); cloud.offer(CloudOperation(id: "z", tool: "x", kind: "teleport", source: "s", connection: "c", path: "", bodySha: "", createdAt: Self.created, attempts: 0))
        let report = try await run(cloud, input(vault))
        #expect(report.failed == 1 && cloud.acks.last?.state == "failed")
    }
}
