#if DEBUG
import AppKit

/// Debug builds only: a Granola account that answers from memory (`GranolaFixtureTools`), so the Settings window and a sync can
/// be run, shown and tested with no account and no network.
@MainActor final class FakeGranola: GranolaBackend {
    private(set) var credentials: GranolaCredentials?
    let fixture = GranolaFixtureTools()
    /// Makes the next `connect()` fail, to see the error shown.
    var connectFailure: Error?

    init(connected: Bool = true) {
        if connected { credentials = Self.signedIn() }
    }

    static func signedIn() -> GranolaCredentials {
        let claims = try! JSONSerialization.data(withJSONObject: ["email": "noah@example.com", "name": "Noah Shrader"])
        var credentials = GranolaCredentials(clientID: "fake-client", tokenEndpoint: "https://example.invalid/token")
        credentials.receive(GranolaTokens(accessToken: "fake-access", refreshToken: "fake-refresh", idToken: "e30.\(claims.base64URL).sig"))
        return credentials
    }

    func connect() async throws {
        try? await Task.sleep(for: .milliseconds(200))
        if let connectFailure { throw connectFailure }
        credentials = Self.signedIn()
    }

    func disconnect() { credentials = nil }

    func tools() async throws -> GranolaTools {
        guard credentials?.isConnected == true else { throw GranolaReconnectNeeded(reason: "Connect your Granola account in Settings first.") }
        return fixture
    }

    func confirmIdentity() { credentials?.identityConfirmed = true }

    /// Four meetings: two of them the person's own, one a teammate's (Granola says so), one unlabelled and a teammate's.
    func seedMeetings() {
        func meeting(_ id: String, _ title: String, at: String, mine: Bool?, creator: String, attachments: String = "") -> (id: String, xml: String) {
            let label = mine.map { " captured_by_me=\"\($0)\"" } ?? ""
            let people = "\(creator) (note creator), Ada Lovelace <ada@example.com>"
            return (id, "<meeting id=\"\(id)\" title=\"\(title)\" meeting_at=\"\(at)\"\(label)><known_participants>\(people)</known_participants><private_notes>Remember the demo.</private_notes><summary>## Decisions\n- Ship tables\n- Port Granola\n\n## Next steps\nFollow up on Friday.</summary>\(attachments)</meeting>")
        }
        let noah = "Noah Shrader <noah@example.com>", zed = "Zed Teammate <zed@example.com>"
        let shots = "<attachments count=\"2\"><attachment id=\"aaaaaaaa-0001\" at=\"0:00\"/><attachment id=\"bbbbbbbb-0002\" at=\"0:40\"/></attachments>"
        fixture.serve([
            meeting("m-weekly", "Weekly Sync", at: "2026-12-16T15:30:00Z", mine: true, creator: noah, attachments: shots),
            meeting("m-theirs", "Teammate 1:1", at: "2026-12-16T17:00:00Z", mine: false, creator: zed),
            meeting("m-unlabelled", "Planning Review", at: "2026-12-15T14:00:00Z", mine: nil, creator: noah),
            meeting("m-unlabelled-theirs", "Design Crit", at: "2026-12-14T14:00:00Z", mine: nil, creator: zed),
        ])
        fixture.transcripts["m-weekly"] = "[15:30:05] Microphone: Let's start with the roadmap.\n\n[15:30:20] System audio: Sounds good, tables first.\n\n[15:31:10] Microphone: Then the Granola port."
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).base64EncodedString()
        fixture.attachmentBlocks["aaaaaaaa-0001"] = [.image(data: png, mimeType: "image/png"), .text("{\"attachment_id\":\"aaaaaaaa-0001\",\"captured_at\":\"2026-12-16T15:30:15Z\"}")]
        fixture.attachmentBlocks["bbbbbbbb-0002"] = [.image(data: png, mimeType: "image/png"), .text("{\"attachment_id\":\"bbbbbbbb-0002\",\"captured_at\":\"2026-12-16T15:31:15Z\"}")]
    }
}

extension GranolaModel {
    /// `-devGranola`: a model on a fake account, with the scenario started once the workspace is up.
    static func makeScenarioModel(store: WorkspaceStore) -> GranolaModel {
        let fake = FakeGranola()
        fake.seedMeetings()
        let model = GranolaModel(store: store, backend: fake)
        Task { @MainActor in await model.runScenario(fake) }
        return model
    }

    /// Drives the real model, engine, files and settings against the fake account, inside the sandbox. Run it with `-devWorkspace`
    /// on a disposable workspace; it writes notes into it.
    private func runScenario(_ fake: FakeGranola) async {
        let scenario = Scenario()
        let check = scenario.check, wait = scenario.wait
        guard await wait(15, { hasWorkspace }), let root = store.workspaceURL else { check("a workspace is open", false); exit(1) }
        let fm = FileManager.default
        func read(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
        let weekly = "Meetings/Weekly Sync.md"

        // a person's note, to link an attendee to
        try? fm.createDirectory(at: root.appendingPathComponent("People"), withIntermediateDirectories: true)
        try? Data("---\nemails: [ada@example.com]\n---\nAda".utf8).write(to: root.appendingPathComponent("People/Ada Lovelace.md"))
        await store.refreshIndex()

        check("settings start at the plugin's defaults", settings == GranolaSettings())
        check("a connected account is shown as connected", connection == .connected && accountLabel == "noah@example.com")
        check("nothing syncs until it is enabled", !canSync)
        check("the meetings folder is offered before it exists", folderChoices.contains("Meetings") && folderChoices.contains("People"))

        // enabling syncs at once (the last sync is remembered across launches, so wait for a new one)
        let earlier = lastSync
        setEnabled(true)
        check("enabling saves the setting", settings.enabled)
        check("enabling a connected account syncs", await wait(30) { lastSync != earlier && !isSyncing })
        let report = lastSync?.message ?? ""
        FileHandle.standardError.write(Data("SCENARIO INFO \(report)\n".utf8))
        check("the report counts what was written and what was left", report == "Granola sync complete: added 2 meetings, skipped 2.")
        check("the person's labelled meeting is a note", read(weekly) != nil)
        check("a meeting Granola leaves unlabelled is matched to the account by its creator", read("Meetings/Planning Review.md") != nil)
        check("a teammate's meeting is not imported, labelled or not", read("Meetings/Teammate 1:1.md") == nil && read("Meetings/Teammate 11.md") == nil && read("Meetings/Design Crit.md") == nil)
        let note = read(weekly) ?? ""
        check("the note carries the meeting id and date", note.hasPrefix("---\ngranola_id: m-weekly\ndate: 2026-12-16\n---\n"))
        check("the attendee with a note is linked to it", note.contains("[[Ada Lovelace]]"))
        check("the recorder is named in the transcript", note.contains("- Noah: Let's start with the roadmap."))
        check("screenshots sit in the transcript where they were taken", note.contains("![[granola-20261216T153015Z-aaaaaaaa.png]]") && note.contains("![[granola-20261216T153115Z-bbbbbbbb.png]]"))
        check("screenshots are saved in the attachments folder", fm.fileExists(atPath: root.appendingPathComponent("_attachments/granola-20261216T153015Z-aaaaaaaa.png").path))
        check("the workspace's index knows the new notes", store.index.notesByID[weekly] != nil)
        check("the transcript starts folded", store.state.folds[weekly] == ["4|Transcript|0"])
        check("an account that matched a meeting is trusted from then on", fake.credentials?.identityConfirmed == true)

        // an automatic sync leaves a note that is there alone; the Sync button refreshes it
        try? Data((note + "\nMy own line.\n").utf8).write(to: root.appendingPathComponent(weekly))
        await sync(manual: false)
        check("an automatic sync keeps what was written in a note", read(weekly)?.contains("My own line.") == true)
        check("it says it skipped them", lastSync?.message.contains("skipped") == true)
        await syncNow()
        check("the Sync button refreshes the note", read(weekly)?.contains("My own line.") == false)
        check("it says it updated them", lastSync?.message.contains("updated") == true)

        // settings are the workspace's: they are in its state file, and a later launch finds them
        setInterval(.every60Minutes); setTimeRange(.lastWeek); setMeetingsFolder("Work/Calls")
        store.settings.flush()
        let saved = (try? String(contentsOf: WorkspaceStateFile.url(in: root), encoding: .utf8)) ?? ""
        check("the choices are saved in the workspace's state file", saved.contains("\"60m\"") && saved.contains("\"last_week\"") && saved.contains("Work/Calls"))
        check("a folder that does not exist yet is still the one chosen", chosenFolder == "Work/Calls" && folderChoices.contains("Work/Calls"))
        check("the sign-in is not in the workspace's state file", !saved.contains("fake-access") && !saved.contains("fake-refresh"))
        setInterval(.every15Minutes); setTimeRange(.last30Days); setMeetingsFolder("Meetings")

        // an account Granola no longer accepts
        fake.fixture.failListing = GranolaReconnectNeeded(reason: "Granola refused to renew the sign-in. Reconnect your account in Settings.")
        await syncNow()
        check("a refused sign-in asks the person to reconnect", connection == .needsReconnect("Granola refused to renew the sign-in. Reconnect your account in Settings."))
        check("and is reported as the sync's result", lastSync?.status == .error)
        check("a sync waits until they have", !canSync)
        fake.fixture.failListing = nil
        fake.connectFailure = GranolaConnectError.failed("Granola did not allow the connection: nope")
        await connect()
        check("a connection that fails says why and stays as it was", connectError == "Granola did not allow the connection: nope" && connection != .connected)
        fake.connectFailure = nil
        await connect()
        check("connecting again works", connection == .connected && connectError == nil)

        disconnect()
        check("disconnecting forgets the account", connection == .disconnected && accountLabel == nil && fake.credentials == nil)
        check("and stops syncing", !canSync)

        // the Keychain, under a name of its own so the real sign-in is never touched
        let keychain = KeychainGranolaCredentialStore(service: "com.noahshrader.NoahOSNotes.granola.scenario-\(UUID().uuidString)")
        let sample = FakeGranola.signedIn()
        check("the Keychain starts empty", keychain.load() == nil)
        check("a sign-in is saved to the Keychain", (try? keychain.save(sample)) != nil)
        check("and read back whole", keychain.load() == sample)
        var changed = sample; changed.identityConfirmed = true
        check("a saved sign-in is replaced, not added to", (try? keychain.save(changed)) != nil && keychain.load() == changed)
        keychain.remove()
        check("and removed", keychain.load() == nil)

        if CommandLine.arguments.contains("-devHold") {
            await connect()
            store.noteSelection = weekly
            // through the app menu's own item, as ⌘, would
            NSApp.activate(ignoringOtherApps: true)
            let appMenu = NSApp.mainMenu?.items.first?.submenu
            let item = appMenu?.items.first { $0.title.hasPrefix("Settings") }
            check("the app menu has a Settings item with ⌘,", item?.keyEquivalent == "," && item?.keyEquivalentModifierMask == .command)
            if let item, let appMenu { appMenu.performActionForItem(at: appMenu.index(of: item)) }
            try? await Task.sleep(for: .seconds(60))
        }
        scenario.finish()
    }
}
#endif
