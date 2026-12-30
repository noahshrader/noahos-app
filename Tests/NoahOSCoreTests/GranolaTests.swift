import Testing
import Foundation
@testable import NoahOSCore

// MARK: Parsing what Granola sends

@Suite struct GranolaPayloadTests {
    private let payload = """
    Some preamble.
    <meeting id="abc-123" title="Planning &amp; Roadmap" meeting_at="2026-12-16T15:30:00Z" captured_by_me="true" attachment_count="3">
    <known_participants>Ada Lovelace from Analytical <ada@example.com> (note creator), Charles Babbage <cb@example.com></known_participants>
    <private_notes>
    my notes
    </private_notes>
    <summary>
    ## Decisions
    ship it
    </summary>
    <attachments count="2">
    <attachment id="11111111-aaaa" at="0:05" />
    <attachment id="22222222-bbbb" at="1:02:03"/>
    </attachments>
    </meeting>
    <meeting id="second" title="Other" date="Dec 1, 2026"><summary>x</summary></meeting>
    <meeting title="No id"></meeting>
    """

    @Test func readsMeetingsAndTheirFields() {
        let meetings = GranolaPayload.meetings(in: payload)
        #expect(meetings.map(\.id) == ["abc-123", "second"])
        let first = meetings[0]
        #expect(first.title == "Planning &amp; Roadmap")   // decoded later, when the note is built
        #expect(first.date == "2026-12-16T15:30:00Z")
        #expect(first.capturedByMe == true)
        #expect(first.attachmentCount == 3)
        #expect(first.privateNotes == "my notes")
        #expect(first.summary == "## Decisions\nship it")
        #expect(first.attachments == [GranolaAttachmentListing(id: "11111111-aaaa", offsetSeconds: 5), GranolaAttachmentListing(id: "22222222-bbbb", offsetSeconds: 3723)])
        #expect(meetings[1].capturedByMe == nil)
        #expect(meetings[1].date == "Dec 1, 2026")
    }

    @Test func readsParticipantsWithOrganizationAndCreator() {
        let people = GranolaPayload.meetings(in: payload)[0].participants
        #expect(people == [
            GranolaParticipant(name: "Ada Lovelace", email: "ada@example.com", organization: "Analytical", isCreator: true),
            GranolaParticipant(name: "Charles Babbage", email: "cb@example.com", organization: "", isCreator: false),
        ])
        #expect(GranolaPayload.knownParticipants("  ").isEmpty)
    }

    @Test func detailsCarryWhatTheListingKnew() {
        let listed = [GranolaMeetingSummary(id: "a", title: "", date: "", capturedByMe: true, participants: [], privateNotes: "", summary: "", attachments: [], attachmentCount: 4)]
        let detail = [GranolaMeetingSummary(id: "a", title: "", date: "", capturedByMe: nil, participants: [], privateNotes: "", summary: "", attachments: [], attachmentCount: 2)]
        let merged = GranolaPayload.carryingListingFields(detail, from: listed)
        #expect(merged[0].capturedByMe == true)
        #expect(merged[0].attachmentCount == 4)
    }

    @Test func decodesEntities() {
        #expect(GranolaText.decodeEntities("Tom &amp; Jerry&#39;s &#x2019; &unknown; a&nbsp;b") == "Tom & Jerry's ’ &unknown; a b")
    }
}

@Suite struct GranolaTranscriptTests {
    private func chunks(_ transcript: String, meetingAt: String = "2026-12-16T15:30:00Z", next: Int? = nil) -> String {
        var record: [String: Any] = ["chunks": [["transcript": transcript, "next_chunk_id": next as Any]], "meeting_at": meetingAt, "transcript_version": "v1"]
        if next == nil { record["chunks"] = [["transcript": transcript]] }
        return String(decoding: try! JSONSerialization.data(withJSONObject: record), as: UTF8.self)
    }

    @Test func readsClockStampedTurns() {
        let page = GranolaTranscript.parseChunks(chunks("[15:30:05] Microphone: Hello there\n\n[15:30:20] System audio (Ada): Hi  Tom", next: 10))
        let ms = GranolaDates.milliseconds(fromISO: "2026-12-16T15:30:00Z")!
        #expect(page.result.passages.map(\.speaker) == ["Microphone", "System audio (Ada)"])
        #expect(page.result.passages.map(\.time) == [ms + 5_000, ms + 20_000])
        #expect(page.result.passages[1].text == "Hi Tom")
        #expect(page.nextChunkID == 10)
        #expect(page.version == "v1")
    }

    @Test func aCallPastMidnightRunsIntoTheNextDay() {
        let page = GranolaTranscript.parseChunks(chunks("[00:10:00] Me: late", meetingAt: "2026-12-16T23:50:00Z"))
        let start = GranolaDates.milliseconds(fromISO: "2026-12-16T23:50:00Z")!
        #expect(page.result.passages[0].time == start + 20 * 60_000)
    }

    @Test func theMeetingsOwnOffsetDecidesWhichDayAStampIsOn() {
        let page = GranolaTranscript.parseChunks(chunks("[09:05:00] Me: morning", meetingAt: "2026-12-16T09:00:00-05:00"))
        #expect(page.result.passages[0].time == GranolaDates.milliseconds(fromISO: "2026-12-16T09:05:00-05:00"))
    }

    @Test func readsOlderOffsetStamps() {
        let page = GranolaTranscript.parseChunks(chunks("[1:05] Me: hi\n\nno stamp or speaker"))
        #expect(page.result.passages[0].offsetMs == 65_000)
        #expect(page.result.passages[0].time == nil)
        #expect(page.result.passages[1].speaker == "")
    }

    @Test func classifiesFailures() {
        let plan = GranolaTranscript.parseChunks("Transcripts are only available on paid Granola plans. Upgrade your plan.")
        #expect(plan.result.planBlocked && !plan.result.rateLimited)
        let throttled = GranolaTranscript.parseChunks("{\"error\": \"Rate limit exceeded. Retry after 12 seconds\"}")
        #expect(throttled.result.rateLimited && !throttled.result.planBlocked)
        #expect(GranolaTranscript.retryAfterMs("Retry after 12 seconds") == 12_000)
        #expect(GranolaTranscript.retryAfterMs("retry-after: 2 minutes") == 120_000)
        #expect(GranolaTranscript.retryAfterMs("retry after 500ms") == 500)
        #expect(GranolaTranscript.retryAfterMs("slow down") == 0)
        #expect(GranolaTranscript.parseChunks("{\"status\":\"out_of_range\"}").result == GranolaTranscriptResult())
        #expect(!GranolaTranscript.parseChunks("", isError: true).result.unavailableReason.isEmpty)
        // a transcript that merely mentions limits is not a refusal
        #expect(!GranolaTranscript.isRateLimit("Me: I think we hit the rate limit yesterday"))
    }

    @Test func aSavedTranscriptIsReusedUnlessItIsARawPayload() {
        #expect(GranolaTranscript.isReusable("- Me: hi"))
        #expect(!GranolaTranscript.isReusable(""))
        #expect(!GranolaTranscript.isReusable("{\"transcript\": \"x\"}"))
        #expect(!GranolaTranscript.isReusable("caf\\u00e9"))
    }

    @Test func anchorsOffsetTurnsToTheClock() {
        let passages = [GranolaTranscriptPassage(speaker: "Me", time: nil, offsetMs: 60_000, text: "alpha bravo charlie delta echo foxtrot golf hotel")]
        let probe = String(passages[0].text.prefix(40))
        let start = GranolaTranscript.estimatedStart(of: passages, from: [GranolaSearchHit(time: 1_000_000, text: probe)])
        #expect(start == 940_000)
        #expect(GranolaTranscript.anchored(passages, to: 940_000)[0].time == 1_000_000)
        #expect(GranolaTranscript.estimatedStart(of: passages, from: [GranolaSearchHit(time: 1, text: "short")]) == nil)
        #expect(GranolaTranscript.anchorKeywords(in: passages) == ["alpha", "bravo", "charlie", "delta", "foxtrot", "hotel"])
    }

    @Test func readsSearchHits() {
        let json = "{\"meetings\":[{\"passages\":[{\"time\":\"2026-12-16T15:31:00Z\",\"text\":\"hello\"},{\"time\":\"bad\",\"text\":\"x\"}]}]}"
        #expect(GranolaTranscript.searchHits(in: json) == [GranolaSearchHit(time: GranolaDates.milliseconds(fromISO: "2026-12-16T15:31:00Z")!, text: "hello")])
    }
}

@Suite struct GranolaScreenshotTests {
    @Test func fileNameCarriesTheCaptureTime() {
        let ms = GranolaDates.milliseconds(fromISO: "2026-12-16T15:30:05Z")!
        let name = GranolaScreenshots.fileName(attachmentID: "ABCDEF12-3456-7890", capturedAt: ms, mimeType: "image/jpeg")
        #expect(name == "granola-20261216T153005Z-abcdef12.jpg")
        let parsed = GranolaScreenshots.parseFileName(name)
        #expect(parsed?.shortID == "abcdef12")
        #expect(parsed?.capturedAt == ms)
        #expect(GranolaScreenshots.parseFileName("photo.png") == nil)
        #expect(GranolaScreenshots.fileName(attachmentID: "abcdef12", capturedAt: ms, mimeType: "image/png").hasSuffix(".png"))
    }

    @Test func pairsEachImageWithTheDescriptionThatFollowsIt() {
        let blocks: [GranolaToolBlock] = [
            .image(data: "AAAA", mimeType: "image/png"), .text("{\"attachment_id\":\"a1\",\"captured_at\":\"2026-12-16T15:30:05Z\"}"),
            .image(data: "BBBB", mimeType: "image/png"), .text("{\"attachment_id\":\"a2\",\"captured_at\":\"2026-12-16T15:31:05Z\",\"image_quality_notice\":\"blank\"}"),
            .image(data: "CCCC", mimeType: "image/png"), .text("{\"attachment_id\":\"a3\",\"error\":\"gone\"}"),
            .text("{\"left_out_attachment_ids\":[\"a4\"]}"),
        ]
        let response = GranolaScreenshots.parseResponse(blocks)
        #expect(response.received.map(\.id) == ["a1", "a2"])
        #expect(response.received.map(\.lowQuality) == [false, true])
        #expect(response.leftOutIDs == ["a4"])
    }

    @Test func oneKnownCaptureTimeAnchorsTheRest() {
        let listings = [GranolaAttachmentListing(id: "a", offsetSeconds: 10), GranolaAttachmentListing(id: "b", offsetSeconds: 70), GranolaAttachmentListing(id: "c", offsetSeconds: nil)]
        let times = GranolaScreenshots.captureTimes(listings: listings, known: ["a": 100_000])
        #expect(times["b"] == 160_000)
        #expect(times["c"] == nil)
    }
}

@Suite struct GranolaOwnershipTests {
    private func meeting(_ mine: Bool?, _ people: [GranolaParticipant] = []) -> GranolaMeetingSummary {
        GranolaMeetingSummary(id: "m", title: "", date: "", capturedByMe: mine, participants: people, privateNotes: "", summary: "", attachments: [], attachmentCount: 0)
    }
    private let me = GranolaOwnerIdentities(GranolaAccountIdentity(email: "Noah@Example.com", name: "Noah  Shrader"))
    private func person(_ name: String, _ email: String, creator: Bool = false) -> GranolaParticipant { GranolaParticipant(name: name, email: email, organization: "", isCreator: creator) }

    @Test func granolasLabelWinsWhenThereIsOne() {
        #expect(GranolaOwnership.verdict(for: meeting(true), identities: GranolaOwnerIdentities()) == .owned)
        #expect(GranolaOwnership.verdict(for: meeting(false, [person("Noah Shrader", "noah@example.com", creator: true)]), identities: me) == .notOwned)
    }

    @Test func anUnlabelledMeetingIsMatchedByTheCreatorsEmailOrName() {
        #expect(GranolaOwnership.verdict(for: meeting(nil, [person("Someone", "noah@example.com", creator: true)]), identities: me) == .owned)
        #expect(GranolaOwnership.verdict(for: meeting(nil, [person("noah shrader", "", creator: true), person("Zed", "z@example.com")]), identities: me) == .owned)
        // the creator decides: being an attendee of someone else's meeting does not make it yours
        #expect(GranolaOwnership.verdict(for: meeting(nil, [person("Ada", "ada@example.com", creator: true), person("Noah", "noah@example.com")]), identities: me) == .notOwned)
        #expect(GranolaOwnership.verdict(for: meeting(nil), identities: me) == .unknown)
    }

    @Test func withoutAnIdentityUnlabelledMeetingsAreHeldBack() {
        let result = GranolaOwnership.resolve([meeting(nil, [person("A", "a@example.com")]), meeting(true)], identities: GranolaOwnerIdentities(), identityConfirmed: false)
        #expect(result.state == .noIdentity)
    }

    @Test func anAccountThatMatchesNothingIsDistrustedUntilItHasMatchedOnce() {
        let others = [meeting(nil, [person("A", "a@example.com", creator: true)]), meeting(true)]
        let unconfirmed = GranolaOwnership.resolve(others, identities: me, identityConfirmed: false)
        #expect(unconfirmed.state == .identityUnmatched)
        #expect(unconfirmed.verdicts == [.unknown, .owned])
        #expect(GranolaOwnership.resolve(others, identities: me, identityConfirmed: true).state == .applied)
        let matched = GranolaOwnership.resolve([meeting(nil, [person("N", "noah@example.com", creator: true)]), others[0]], identities: me, identityConfirmed: false)
        #expect(matched.state == .applied)
        #expect(matched.verdicts == [.owned, .notOwned])
    }
}

@Suite struct GranolaReportTests {
    @Test func saysWhatWasDoneAndWhatWasHeldBack() {
        let plain = GranolaSyncReport.make(inserted: 2, updated: 1, skipped: 3, failed: 0, unknownOwner: 0, undated: 0, ownerFilterState: .applied, detailsRateLimited: false)
        #expect(plain.message == "Granola sync complete: added 2 meetings, updated 1, skipped 3.")
        #expect(plain.status == .success)
        #expect(GranolaSyncReport.make(inserted: 1, updated: 0, skipped: 0, failed: 0, unknownOwner: 0, undated: 0, ownerFilterState: .applied, detailsRateLimited: false).message == "Granola sync complete: added 1 meeting.")
        let held = GranolaSyncReport.make(inserted: 0, updated: 0, skipped: 0, failed: 0, unknownOwner: 1, undated: 2, ownerFilterState: .noIdentity, detailsRateLimited: true)
        #expect(held.status == .warning)
        #expect(held.message.contains("rate-limited") && held.message.contains("not identified") && held.message.contains("1 meeting, so it was") && held.message.contains("2 meetings"))
        #expect(GranolaSyncReport.make(inserted: 0, updated: 0, skipped: 0, failed: 0, unknownOwner: 0, undated: 0, ownerFilterState: .applied, detailsRateLimited: false).message == "Granola sync complete.")
    }

    @Test func retriesOnlyThrottlesAndHonoursTheWait() async {
        let waits = Waits()
        var calls = 0
        let policy = GranolaRetryPolicy(attempts: 3, baseMs: 1_000, maxMs: 5_000)
        let (value, throttled) = await GranolaRetry.throttled(policy, pause: { await waits.add($0) }, throttle: { (text: String) -> String? in text == "wait" ? "retry after 3 seconds" : nil }, request: { calls += 1; return calls < 3 ? "wait" : "ok" })
        #expect(value == "ok" && !throttled && calls == 3)
        #expect(await waits.values == [3_000, 3_000])   // the named wait, not less than the backoff

        calls = 0
        let stuck = await GranolaRetry.throttled(policy, pause: { await waits.add($0) }, throttle: { (_: String) -> String? in "slow down" }, request: { calls += 1; return "x" })
        #expect(stuck.throttled && calls == 3)
        calls = 0
        let immediate = await GranolaRetry.throttled(policy, pause: { await waits.add($0) }, throttle: { (_: String) -> String? in nil }, request: { calls += 1; return "x" })
        #expect(!immediate.throttled && calls == 1)
    }
}

actor Waits {
    private(set) var values: [Double] = []
    func add(_ value: Double) { values.append(value) }
}

// MARK: The note

@Suite struct GranolaNoteTests {
    private func input(_ transcript: String = "", screenshots: [GranolaScreenshot] = [], missing: Bool = false, shortfall: GranolaScreenshotShortfall = .none) -> GranolaMeetingNoteInput {
        GranolaMeetingNoteInput(meetingID: "abc", granolaURL: "https://notes.granola.ai/d/abc", date: "2026-12-16", startTime: "3:30 PM", attendees: ["[[Ada]]", "Charles"],
                                privateNotes: "my notes", summary: "## Decisions\nship it\nFine &amp; dandy", transcript: transcript, screenshots: screenshots, transcriptMissing: missing, screenshotShortfall: shortfall)
    }

    @Test func buildsTheNote() {
        #expect(GranolaNoteBuilder.note(input("- Me: hi")) == """
        ---
        granola_id: abc
        date: 2026-12-16
        ---
        #### Details
        - Date: 2026-12-16
        - Time: 3:30 PM
        - Granola: [Open meeting](https://notes.granola.ai/d/abc)
        - Attendees: [[Ada]], Charles
        #### Notes
        my notes
        #### Summary
        ##### Decisions
        ship it
        Fine & dandy
        #### Transcript
        - Me: hi

        """)
    }

    @Test func saysWhatGranolaCouldNotProvide() {
        let note = GranolaNoteBuilder.note(input(missing: true, shortfall: .some))
        #expect(note.contains("*Transcript and some screenshots not available from Granola.*"))
        #expect(!note.contains("#### Transcript"))
        #expect(GranolaNoteBuilder.note(input(missing: false, shortfall: .all)).contains("*Screenshots not available from Granola.*"))
    }

    @Test func granolasHeadingsNeverBecomeTheNotesOwn() {
        var i = input()
        i.summary = "# Big\ntext\nSetext\n======\n<h2>Html <b>head</b></h2>\n  - indented\n\n\n\nafter"
        let note = GranolaNoteBuilder.note(i)
        #expect(note.contains("##### Big\ntext\n##### Setext\n##### Html head\n\t- indented\nafter"))
    }

    @Test func theFoldKeysNameTheLongSectionsTheEditorWillSee() {
        let shot = GranolaScreenshot(id: "a", capturedAt: nil, fileName: "granola-20261216T153005Z-aaaaaaaa.png")
        let note = GranolaNoteBuilder.note(input("- Me: hi", screenshots: [shot]))
        let keys = Set(LivePreviewModel.parse(note).headings.map(\.key))
        let folded = GranolaNoteBuilder.foldedHeadingKeys(in: note)
        #expect(folded.count == 2 && Set(folded).isSubset(of: keys))
        #expect(GranolaNoteBuilder.foldedHeadingKeys(in: GranolaNoteBuilder.note(input())).isEmpty)
    }

    @Test func placesScreenshotsAfterTheTurnBeforeThem() {
        let t0 = 1_000_000.0
        let passages = [
            GranolaTranscriptPassage(speaker: "Microphone", time: t0, offsetMs: nil, text: "one"),
            GranolaTranscriptPassage(speaker: "Microphone", time: t0 + 10_000, offsetMs: nil, text: "two"),
            GranolaTranscriptPassage(speaker: "System audio", time: t0 + 20_000, offsetMs: nil, text: "three"),
        ]
        let early = GranolaScreenshot(id: "e", capturedAt: t0 + 5_000, fileName: "e.png")
        let late = GranolaScreenshot(id: "l", capturedAt: t0 + 99_000, fileName: "l.png")
        let untimed = GranolaScreenshot(id: "u", capturedAt: nil, fileName: "u.png")
        let rendered = GranolaNoteBuilder.renderTranscript(passages, screenshots: [late, untimed, early], names: GranolaSpeakerNames(me: "Noah", soleOther: "Ada"))
        #expect(rendered.markdown == "- Noah: one\n\n![[e.png]]\n\n- Noah: two\n- Ada: three\n\n![[l.png]]")
        #expect(rendered.placedIDs == ["e", "l"])
        #expect(GranolaNoteBuilder.isCurrentTranscript(rendered.markdown))
        #expect(GranolaNoteBuilder.isEmbedded(rendered.markdown, early))
        #expect(!GranolaNoteBuilder.isEmbedded(rendered.markdown, untimed))
    }

    @Test func untimedTranscriptsPlaceNoScreenshotsAndAloneInARoomHasNoNames() {
        let passages = [GranolaTranscriptPassage(speaker: "Microphone", time: nil, offsetMs: 0, text: "# not a heading"), GranolaTranscriptPassage(speaker: "Microphone", time: nil, offsetMs: 1, text: "- nor a list")]
        let shot = GranolaScreenshot(id: "s", capturedAt: 5, fileName: "s.png")
        let rendered = GranolaNoteBuilder.renderTranscript(passages, screenshots: [shot], names: GranolaSpeakerNames())
        #expect(rendered.placedIDs.isEmpty)
        #expect(rendered.markdown == "- \\# not a heading\n- \\- nor a list")
    }

    @Test func unnamedOthersAreOnlyNamedWhenThereIsOneToName() {
        let passages = [GranolaTranscriptPassage(speaker: "Microphone", time: nil, offsetMs: nil, text: "a"), GranolaTranscriptPassage(speaker: "System audio", time: nil, offsetMs: nil, text: "b")]
        #expect(GranolaNoteBuilder.renderTranscript(passages, screenshots: [], names: GranolaSpeakerNames(me: "Noah", soleOther: "")).markdown == "- Noah: a\n- Them: b")
        #expect(GranolaNoteBuilder.renderTranscript(passages, screenshots: [], names: GranolaSpeakerNames(me: "", soleOther: "Ada")).markdown == "- Me: a\n- Ada: b")
    }

    @Test func readsTheIdAndTheSectionsOfANoteBack() {
        let note = GranolaNoteBuilder.note(input("- Me: hi"))
        #expect(GranolaNoteBuilder.meetingID(inNote: note) == "abc")
        #expect(GranolaNoteBuilder.meetingID(inNote: "---\ngranola_id: \"q 1\"\n---\nx") == "q 1")
        #expect(GranolaNoteBuilder.meetingID(inNote: "no frontmatter\ngranola_id: x") == nil)
        #expect(GranolaNoteBuilder.transcriptSection(of: note) == "- Me: hi")
        #expect(GranolaNoteBuilder.transcriptSection(of: "#### Summary\nx") == "")
    }

    @Test func decidesWhatToDoWithANoteThatIsThere() {
        #expect(GranolaNoteBuilder.placement(existing: "  \n", preservingLocalEdits: true) == .inserted)
        #expect(GranolaNoteBuilder.placement(existing: "x", preservingLocalEdits: true) == .skippedExisting)
        #expect(GranolaNoteBuilder.placement(existing: "x", preservingLocalEdits: false) == .updated)
    }

    @Test func fileNamesAreSafeToLinkTo() {
        #expect(GranolaNoteBuilder.fileName(forTitle: "  Q4: Plan / Review? [draft] #1 ") == "Q4 Plan - Review draft 1")
        #expect(GranolaNoteBuilder.fileName(forTitle: "...hidden") == "hidden")
        #expect(GranolaNoteBuilder.fileName(forTitle: String(repeating: "a", count: 400)).count == 180)
    }
}

@Suite struct GranolaMeetingDateTests {
    @Test func readsAnInstantInTheMacsTimeZone() {
        let date = GranolaMeetingDate.parse("2026-12-16T23:30:00Z", timeZone: TimeZone(identifier: "America/New_York")!)
        #expect(date?.isoDate == "2026-12-16")
        #expect(date?.startTime == "6:30 PM")
        let late = GranolaMeetingDate.parse("2026-12-17T02:30:00Z", timeZone: TimeZone(identifier: "America/New_York")!)
        #expect(late?.isoDate == "2026-12-16")   // still the 16th where the person is
    }

    @Test func readsTheOlderRenderedDate() {
        let utc = TimeZone(identifier: "UTC")!
        #expect(GranolaMeetingDate.parse("Dec 16, 2026 3:30 PM", timeZone: utc)?.startTime == "3:30 PM")
        #expect(GranolaMeetingDate.parse("Dec 16, 2026", timeZone: utc)?.isoDate == "2026-12-16")
        #expect(GranolaMeetingDate.parse("2026-12-16", timeZone: utc)?.timestamp == nil)
        #expect(GranolaMeetingDate.parse("soon") == nil)
        #expect(GranolaMeetingDate.parse("") == nil)
    }
}

// MARK: Settings and sign-in

@Suite struct GranolaSettingsTests {
    @Test func defaultsMatchThePlugin() {
        let s = GranolaSettings()
        #expect(!s.enabled && s.interval == .every15Minutes && s.timeRange == .last30Days && s.meetingsFolder == "Meetings")
    }

    @Test func choicesHaveTheSameWordingAndValuesAsTheObsidianPlugin() {
        #expect(GranolaSyncInterval.allCases.map(\.rawValue) == ["manual", "startup", "15m", "30m", "60m", "12h"])
        #expect(GranolaSyncInterval.allCases.map(\.title) == ["Manual only", "Sync on startup only", "Every 15 minutes", "Every 30 minutes", "Every 60 minutes", "Every 12 hours"])
        #expect(GranolaTimeRange.allCases.map(\.rawValue) == ["this_week", "last_week", "last_30_days"])
        #expect(GranolaTimeRange.allCases.map(\.title) == ["This week", "Last week", "Last 30 days"])
        #expect(GranolaSyncInterval.every30Minutes.seconds == 1800)
        #expect(GranolaSyncInterval.startup.seconds == nil && GranolaSyncInterval.startup.syncsOnStartup && !GranolaSyncInterval.manual.syncsOnStartup)
    }

    @Test func loadsLeniently() throws {
        let partial = try JSONDecoder().decode(GranolaSettings.self, from: Data(#"{"enabled": true, "interval": "30m"}"#.utf8))
        #expect(partial.enabled && partial.interval == .every30Minutes && partial.timeRange == .last30Days)
        let odd = try JSONDecoder().decode(GranolaSettings.self, from: Data(#"{"interval": "every-second", "timeRange": 4}"#.utf8))
        #expect(odd == GranolaSettings())
        var state = WorkspaceState()
        state.granola.enabled = true
        state.granola.meetingsFolder = "Work/Calls"
        let again = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(again.granola == state.granola)
        let older = try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"version": 1, "pins": ["a.md"]}"#.utf8))
        #expect(older.granola == GranolaSettings() && older.pins == ["a.md"])
    }

    @Test func theFolderCannotLeaveTheWorkspace() {
        var s = GranolaSettings()
        s.meetingsFolder = "../../etc//./Calls/"
        #expect(s.folderPath == "etc/Calls")
        s.meetingsFolder = "  "
        #expect(s.folderPath == "Meetings")
    }

    @Test func theFolderFollowsARenamedFolder() {
        var state = WorkspaceState()
        state.granola.meetingsFolder = "Work/Meetings"
        state.movedFolder(from: "Work", to: "Archive/Work")
        #expect(state.granola.meetingsFolder == "Archive/Work/Meetings")
    }
}

@Suite struct GranolaAuthTests {
    private func jwt(_ claims: [String: Any]) -> String {
        let payload = try! JSONSerialization.data(withJSONObject: claims)
        return "e30.\(payload.base64URL).sig"
    }

    @Test func pkceMatchesTheRFCExample() {
        let pkce = GranolaOAuth.PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let fresh = GranolaOAuth.PKCE()
        #expect(fresh.verifier.count >= 43 && fresh.verifier != GranolaOAuth.PKCE().verifier)
    }

    @Test func buildsTheAuthorizationAddress() throws {
        let url = try #require(GranolaOAuth.authorizationURL(endpoint: URL(string: "https://mcp-auth.granola.ai/oauth2/authorize")!, clientID: "client 1", pkce: .init(verifier: "v"), state: "st"))
        let items = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
        #expect(items["response_type"] == "code" && items["client_id"] == "client 1" && items["state"] == "st")
        #expect(items["redirect_uri"] == "noahos://granola-auth" && items["code_challenge_method"] == "S256" && items["resource"] == "https://mcp.granola.ai/mcp")
        #expect(Set(items["scope"]!.split(separator: " ")) == ["mcp", "openid", "email", "profile", "offline_access"])
    }

    @Test func readsTheCodeFromTheCallbackOnlyIfItAnswersThisRequest() throws {
        #expect(try GranolaOAuth.code(fromCallback: URL(string: "noahos://granola-auth?code=abc&state=s1&iss=x")!, expectingState: "s1") == "abc")
        #expect(throws: GranolaOAuth.CallbackError.stateMismatch) { try GranolaOAuth.code(fromCallback: URL(string: "noahos://granola-auth?code=abc&state=other")!, expectingState: "s1") }
        #expect(throws: GranolaOAuth.CallbackError.denied("No thanks")) { try GranolaOAuth.code(fromCallback: URL(string: "noahos://granola-auth?error=access_denied&error_description=No%20thanks")!, expectingState: "s1") }
        #expect(throws: GranolaOAuth.CallbackError.noCode) { try GranolaOAuth.code(fromCallback: URL(string: "noahos://granola-auth?state=s1")!, expectingState: "s1") }
    }

    @Test func formBodiesAreEncodedStrictly() {
        let body = String(decoding: GranolaOAuth.tokenBody(code: "a b&c=d", clientID: "id", verifier: "v"), as: UTF8.self)
        #expect(body.contains("code=a%20b%26c%3Dd") && body.contains("grant_type=authorization_code") && body.contains("redirect_uri=noahos%3A%2F%2Fgranola-auth"))
        let refresh = String(decoding: GranolaOAuth.refreshBody(refreshToken: "r", clientID: "id"), as: UTF8.self)
        #expect(refresh.hasPrefix("grant_type=refresh_token&refresh_token=r&client_id=id"))
    }

    @Test func registersAPublicClient() throws {
        let body = try #require(try JSONSerialization.jsonObject(with: GranolaOAuth.registrationBody()) as? [String: Any])
        #expect(body["token_endpoint_auth_method"] as? String == "none")
        #expect(body["redirect_uris"] as? [String] == ["noahos://granola-auth"])
    }

    @Test func readsTheIdentityFromTheIdToken() {
        #expect(GranolaAccountIdentity.decoding(idToken: jwt(["email": " Noah@Example.com ", "name": "Noah Shrader"])) == GranolaAccountIdentity(email: "Noah@Example.com", name: "Noah Shrader"))
        #expect(GranolaAccountIdentity.decoding(idToken: jwt(["given_name": "Noah", "family_name": "S"])).name == "Noah S")
        #expect(!GranolaAccountIdentity.decoding(idToken: "garbage").isKnown)
        #expect(!GranolaAccountIdentity.decoding(idToken: nil).isKnown)
    }

    @Test func tokensExpireAndKeepTheirRefreshToken() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let first = try #require(GranolaTokens(response: ["access_token": "a1", "refresh_token": "r1", "expires_in": 3600], now: now))
        #expect(first.expiresAt == now.addingTimeInterval(3600))
        #expect(!first.isExpired(at: now) && first.isExpired(at: now.addingTimeInterval(3560)))
        let refreshed = try #require(GranolaTokens(response: ["access_token": "a2"], now: now)).keepingRefreshToken(of: first)
        #expect(refreshed.refreshToken == "r1" && refreshed.accessToken == "a2")
        #expect(GranolaTokens(response: ["access_token": "  "]) == nil)
        #expect(GranolaTokens(response: ["error": "invalid_grant"]) == nil)
        #expect(!GranolaTokens(accessToken: "x").isExpired())
    }

    @Test func aDifferentAccountStartsUnconfirmed() throws {
        var credentials = GranolaCredentials(clientID: "c")
        credentials.receive(GranolaTokens(accessToken: "a", idToken: jwt(["email": "a@example.com"])))
        credentials.identityConfirmed = true
        credentials.receive(GranolaTokens(accessToken: "a2", idToken: jwt(["email": "a@example.com"])))
        #expect(credentials.identityConfirmed && credentials.accountLabel == "a@example.com")
        credentials.receive(GranolaTokens(accessToken: "a3", idToken: jwt(["email": "b@example.com"])))
        #expect(!credentials.identityConfirmed && credentials.identity.email == "b@example.com")
        #expect(try JSONDecoder().decode(GranolaCredentials.self, from: JSONEncoder().encode(credentials)) == credentials)
    }
}

// MARK: The workspace side and a whole sync

@Suite struct GranolaMeetingFilesTests {
    @Test func findsTheFolderUnderTheSpellingOnDisk() {
        let workspace = ScratchWorkspace()
        workspace.write("Work/Meetings/x.md")
        #expect(GranolaMeetingFiles.resolvedFolder("work/meetings", in: workspace.root) == "Work/Meetings")
        #expect(GranolaMeetingFiles.resolvedFolder("Work/New", in: workspace.root) == "Work/New")
    }

    @Test func indexesNotesByMeetingAndNamesNewOnesWithoutClashing() {
        let workspace = ScratchWorkspace()
        workspace.write("Meetings/Plan.md", "---\ngranola_id: m1\n---\nbody")
        workspace.write("Meetings/Other.md", "no id")
        workspace.write("Meetings/Sub/Dup.md", "---\ngranola_id: m1\n---\nbody")
        let files = GranolaMeetingFiles(root: workspace.root, folder: "Meetings")
        var index = files.index()
        #expect(index.byMeetingID.count == 1 && index.byMeetingID["m1"]?.hasPrefix("Meetings/") == true)
        #expect(index.occupied.contains("meetings/plan.md") && index.occupied.contains("meetings/sub/dup.md"))
        #expect(files.newPath(title: "Plan", meetingID: "m2", isoDate: "2026-12-16", occupied: &index.occupied) == "Meetings/Plan (2026-12-16).md")
        #expect(files.newPath(title: "Plan", meetingID: "m3", isoDate: "2026-12-16", occupied: &index.occupied) == "Meetings/Plan (2026-12-16) (2).md")
        #expect(files.newPath(title: "///", meetingID: "m4", isoDate: "", occupied: &index.occupied) == "Meetings/---.md")
        #expect(files.newPath(title: "", meetingID: "m5", isoDate: "", occupied: &index.occupied) == "Meetings/m5.md")
    }

    @Test func aNoteEditedSinceItWasReadIsNotOverwritten() throws {
        let workspace = ScratchWorkspace()
        workspace.write("Meetings/Plan.md", "original")
        let files = GranolaMeetingFiles(root: workspace.root, folder: "Meetings")
        let (text, state) = try #require(files.read("Meetings/Plan.md"))
        #expect(text == "original")
        workspace.write("Meetings/Plan.md", "edited by hand")
        #expect(throws: SaveError.self) { try files.write("synced", to: "Meetings/Plan.md", replacing: state, created: nil) }
        #expect(workspace.read("Meetings/Plan.md") == "edited by hand")
        let fresh = try #require(files.read("Meetings/Plan.md"))
        try files.write("synced", to: "Meetings/Plan.md", replacing: fresh.state, created: nil)
        #expect(workspace.read("Meetings/Plan.md") == "synced")
    }

    @Test func aNewNoteNeverReplacesAFile() throws {
        let workspace = ScratchWorkspace()
        let files = GranolaMeetingFiles(root: workspace.root, folder: "Meetings")
        try files.write("one", to: "Meetings/A.md", replacing: nil, created: Date(timeIntervalSince1970: 86_400))
        #expect(workspace.read("Meetings/A.md") == "one")
        #expect(throws: (any Error).self) { try files.write("two", to: "Meetings/A.md", replacing: nil, created: nil) }
        #expect(workspace.read("Meetings/A.md") == "one")
        let created = try FileManager.default.attributesOfItem(atPath: workspace.root.appendingPathComponent("Meetings/A.md").path)[.creationDate] as? Date
        #expect(created == Date(timeIntervalSince1970: 86_400))
    }

    @Test func screenshotsAreKeptOnceAndFoundAgainByTheirName() throws {
        let workspace = ScratchWorkspace()
        let files = GranolaMeetingFiles(root: workspace.root, folder: "Meetings")
        let name = GranolaScreenshots.fileName(attachmentID: "abcdef12-0000", capturedAt: 1_800_000_000_000, mimeType: "image/png")
        #expect(try files.saveScreenshot(Data([1, 2, 3]), named: name, capturedAt: 1_800_000_000_000) == name)
        #expect(try files.saveScreenshot(Data([9]), named: name, capturedAt: 1_800_000_000_000) == name)   // the same capture again: kept as it was
        #expect(try Data(contentsOf: workspace.root.appendingPathComponent("_attachments/\(name)")) == Data([1, 2, 3]))
        #expect(files.savedScreenshots()["abcdef12"] == GranolaMeetingFiles.SavedScreenshot(fileName: name, capturedAt: 1_800_000_000_000))
    }
}

@Suite struct GranolaSyncTests {
    private func meetingXML(_ id: String, title: String, at: String, mine: Bool? = nil, summary: String = "The summary", people: String = "Noah Shrader <noah@example.com> (note creator), Ada Lovelace <ada@example.com>", attachments: String = "") -> String {
        let captured = mine.map { " captured_by_me=\"\($0)\"" } ?? ""
        return "<meeting id=\"\(id)\" title=\"\(title)\" meeting_at=\"\(at)\"\(captured)><known_participants>\(people)</known_participants><summary>\(summary)</summary>\(attachments)</meeting>"
    }

    private func request(_ workspace: ScratchWorkspace, manual: Bool = false, links: [String: String] = [:], identity: GranolaAccountIdentity = GranolaAccountIdentity(email: "noah@example.com", name: "Noah Shrader")) -> GranolaSyncRequest {
        GranolaSyncRequest(root: workspace.root, settings: GranolaSettings(), manual: manual, identity: identity, identityConfirmed: false, attendeeLinks: links)
    }

    private func tools(_ meetings: [(id: String, xml: String)]) -> GranolaFixtureTools {
        let tools = GranolaFixtureTools()
        tools.serve(meetings)
        return tools
    }

    private let engine = { GranolaSyncEngine(pause: { _ in }) }

    @Test func writesEachMeetingAsItsOwnNoteWithAttendeesLinkedByEmail() async throws {
        let workspace = ScratchWorkspace()
        let fake = tools([("m1", meetingXML("m1", title: "Planning", at: "2026-12-16T15:30:00Z", mine: true))])
        fake.transcripts["m1"] = "[15:30:05] Microphone: Hello\n\n[15:30:20] System audio: Hi there"
        let outcome = try await engine().sync(request(workspace, links: ["ada@example.com": "Ada Lovelace"]), using: fake)

        #expect(outcome.report.inserted == 1 && outcome.report.failed == 0 && outcome.report.status == .success)
        #expect(outcome.insertedNotes.map(\.path) == ["Meetings/Planning.md"])
        #expect(outcome.identityMatched)
        let note = try #require(workspace.read("Meetings/Planning.md"))
        #expect(note.hasPrefix("---\ngranola_id: m1\ndate: 2026-12-16\n---\n"))
        #expect(note.contains("- Attendees: Noah Shrader, [[Ada Lovelace]]"))
        #expect(note.contains("#### Transcript\n- Noah: Hello\n- Ada Lovelace: Hi there"))
        #expect(fake.calls.first == "list:last_30_days")
    }

    @Test func skipsMeetingsSomeoneElseRecordedWithoutFetchingThem() async throws {
        let workspace = ScratchWorkspace()
        let fake = tools([("mine", meetingXML("mine", title: "Mine", at: "2026-12-16T15:30:00Z", mine: true)), ("theirs", meetingXML("theirs", title: "Theirs", at: "2026-12-16T16:30:00Z", mine: false))])
        let outcome = try await engine().sync(request(workspace), using: fake)
        #expect(outcome.report.inserted == 1 && outcome.report.skipped == 1)
        #expect(workspace.exists("Meetings/Mine.md") && !workspace.exists("Meetings/Theirs.md"))
        #expect(!fake.calls.contains { $0.hasPrefix("meetings:") && $0.contains("theirs") })
    }

    @Test func matchesTheCreatorWhenGranolaDoesNotLabelTheMeeting() async throws {
        let workspace = ScratchWorkspace()
        let theirs = meetingXML("t", title: "Theirs", at: "2026-12-16T16:30:00Z", people: "Zed <zed@example.com> (note creator), Noah Shrader <noah@example.com>")
        let mine = meetingXML("m", title: "Mine", at: "2026-12-16T15:30:00Z")
        let outcome = try await engine().sync(request(workspace), using: tools([("t", theirs), ("m", mine)]))
        #expect(workspace.exists("Meetings/Mine.md") && !workspace.exists("Meetings/Theirs.md"))
        #expect(outcome.report.inserted == 1 && outcome.identityMatched)
    }

    @Test func anAccountThatAlreadyHasNotesHereIsNotDistrusted() async throws {
        let workspace = ScratchWorkspace()
        let mine = meetingXML("m", title: "Mine", at: "2026-12-16T15:30:00Z")
        let theirs = meetingXML("t", title: "Theirs", at: "2026-12-16T16:30:00Z", people: "Zed <zed@example.com> (note creator)")
        let fake = tools([("m", mine), ("t", theirs)])
        _ = try await engine().sync(request(workspace), using: fake)   // imports "Mine": it is the account's meeting
        // later, with nothing confirmed (a reconnect), an automatic sync skips "Mine" and sees only a stranger's unlabelled meeting
        let again = try await engine().sync(request(workspace), using: fake)
        #expect(again.report.ownerFilterState == .applied && again.report.status == .success && again.report.inserted == 0)
        #expect(!workspace.exists("Meetings/Theirs.md"))
    }

    @Test func holdsBackUnlabelledMeetingsWhenTheAccountIsUnknown() async throws {
        let workspace = ScratchWorkspace()
        let outcome = try await engine().sync(request(workspace, identity: GranolaAccountIdentity()), using: tools([("m", meetingXML("m", title: "Mine", at: "2026-12-16T15:30:00Z"))]))
        #expect(outcome.report.inserted == 0 && outcome.report.ownerFilterState == .noIdentity && outcome.report.status == .warning)
        #expect(!workspace.exists("Meetings/Mine.md"))
    }

    @Test func anAutomaticSyncLeavesANoteAloneAndTheSyncButtonRefreshesIt() async throws {
        let workspace = ScratchWorkspace()
        let fake = tools([("m1", meetingXML("m1", title: "Planning", at: "2026-12-16T15:30:00Z", mine: true))])
        _ = try await engine().sync(request(workspace), using: fake)
        workspace.write("Meetings/Planning.md", try #require(workspace.read("Meetings/Planning.md")) + "\nmy own line\n")

        let automatic = try await engine().sync(request(workspace), using: fake)
        #expect(automatic.report.skipped == 1 && automatic.report.updated == 0)
        #expect(workspace.read("Meetings/Planning.md")?.contains("my own line") == true)

        fake.details["m1"] = meetingXML("m1", title: "Planning", at: "2026-12-16T15:30:00Z", mine: true, summary: "A new summary")
        let manual = try await engine().sync(request(workspace, manual: true), using: fake)
        #expect(manual.report.updated == 1 && manual.report.inserted == 0)
        let text = try #require(workspace.read("Meetings/Planning.md"))
        #expect(text.contains("A new summary") && !text.contains("my own line"))
    }

    @Test func aMeetingWithNothingInItIsNotImportedAndOneWithoutADateIsCounted() async throws {
        let workspace = ScratchWorkspace()
        let fake = tools([
            ("empty", meetingXML("empty", title: "Empty", at: "2026-12-16T15:30:00Z", mine: true, summary: "No summary")),
            ("undated", meetingXML("undated", title: "Undated", at: "", mine: true)),
        ])
        let outcome = try await engine().sync(request(workspace), using: fake)
        #expect(outcome.report.inserted == 0 && outcome.report.undated == 1 && outcome.report.skipped == 2)
        #expect(outcome.report.status == .warning)
    }

    @Test func twoMeetingsWithTheSameTitleDoNotOverwriteEachOther() async throws {
        let workspace = ScratchWorkspace()
        let fake = tools([("a", meetingXML("a", title: "Standup", at: "2026-12-16T15:30:00Z", mine: true)), ("b", meetingXML("b", title: "Standup", at: "2026-12-17T15:30:00Z", mine: true))])
        let outcome = try await engine().sync(request(workspace), using: fake)
        #expect(outcome.report.inserted == 2)
        #expect(outcome.insertedNotes.map(\.path) == ["Meetings/Standup.md", "Meetings/Standup (2026-12-17).md"])   // oldest first
    }

    @Test func savesScreenshotsAndPlacesThemInTheTranscript() async throws {
        let workspace = ScratchWorkspace()
        let attachments = "<attachments count=\"2\"><attachment id=\"aaaaaaaa-1\" at=\"0:00\"/><attachment id=\"bbbbbbbb-2\" at=\"0:30\"/></attachments>"
        let fake = tools([("m1", meetingXML("m1", title: "Demo", at: "2026-12-16T15:30:00Z", mine: true, attachments: attachments))])
        fake.transcripts["m1"] = "[15:30:05] Microphone: first\n\n[15:30:40] System audio: second"
        let png = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()
        fake.attachmentBlocks["aaaaaaaa-1"] = [.image(data: png, mimeType: "image/png"), .text("{\"attachment_id\":\"aaaaaaaa-1\",\"captured_at\":\"2026-12-16T15:30:10Z\"}")]
        fake.attachmentBlocks["bbbbbbbb-2"] = [.image(data: png, mimeType: "image/png"), .text("{\"attachment_id\":\"bbbbbbbb-2\",\"captured_at\":\"2026-12-16T15:30:40Z\"}")]
        _ = try await engine().sync(request(workspace), using: fake)

        let first = "granola-20261216T153010Z-aaaaaaaa.png", second = "granola-20261216T153040Z-bbbbbbbb.png"
        #expect(workspace.exists("_attachments/\(first)") && workspace.exists("_attachments/\(second)"))
        let note = try #require(workspace.read("Meetings/Demo.md"))
        #expect(note.contains("#### Transcript\n- Noah: first\n\n![[\(first)]]\n\n- Ada Lovelace: second\n\n![[\(second)]]"))
        #expect(!note.contains("#### Screenshots"))

        // a second sync asks for neither the screenshots nor the transcript again
        fake.calls.removeAll()
        _ = try await engine().sync(request(workspace, manual: true), using: fake)
        #expect(!fake.calls.contains { $0.hasPrefix("attachments:") })
    }

    @Test func aTranscriptRefusedByThePlanStopsBeingAskedForInThatSync() async throws {
        let workspace = ScratchWorkspace()
        let fake = tools([("a", meetingXML("a", title: "A", at: "2026-12-16T15:30:00Z", mine: true)), ("b", meetingXML("b", title: "B", at: "2026-12-17T15:30:00Z", mine: true))])
        fake.transcriptError = "Transcripts are only available on paid plans. Upgrade your plan."
        let outcome = try await engine().sync(request(workspace), using: fake)
        #expect(outcome.report.inserted == 2)
        #expect(fake.calls.filter { $0.hasPrefix("transcript:") }.count == 1)
        #expect(workspace.read("Meetings/A.md")?.contains("*Transcript not available from Granola.*") == true)
    }

    @Test func aSignInThatIsNoGoodStopsTheSyncAndIsNotCountedAsAFailedMeeting() async {
        let workspace = ScratchWorkspace()
        let fake = GranolaFixtureTools()
        fake.failListing = GranolaReconnectNeeded(reason: "Reconnect Granola.")
        await #expect(throws: GranolaReconnectNeeded.self) { try await self.engine().sync(self.request(workspace), using: fake) }
    }

    @Test func anEmptyListingIsNotAnError() async throws {
        let outcome = try await engine().sync(request(ScratchWorkspace()), using: tools([]))
        #expect(outcome.report.message == "No meetings found in Granola.")
    }

    @Test func detailsAreFetchedInBatchesAndAThrottleStopsTheRunEarly() async throws {
        let workspace = ScratchWorkspace()
        let fake = GranolaFixtureTools()
        let all = (1...12).map { meetingXML("m\($0)", title: "M\($0)", at: "2026-12-\(String(format: "%02d", $0))T15:00:00Z", mine: true) }
        fake.listing = all.joined(separator: "\n")
        for (i, xml) in all.enumerated() where i < 10 { fake.details["m\(i + 1)"] = xml }   // the second batch gets only a throttle message
        let throttled = ThrottlingTools(base: fake)
        let outcome = try await GranolaSyncEngine(pause: { _ in }).sync(request(workspace), using: throttled)
        #expect(outcome.report.detailsRateLimited && outcome.report.inserted == 10)   // the first batch is kept; later syncs pick up the rest
        #expect(outcome.report.status == .warning)
    }
}

/// Answers the first batch of details and throttles every later one.
final class ThrottlingTools: GranolaTools, @unchecked Sendable {
    let base: GranolaFixtureTools
    private var detailCalls = 0
    init(base: GranolaFixtureTools) { self.base = base }
    func listMeetings(_ range: GranolaTimeRange) async throws -> String { try await base.listMeetings(range) }
    func meetings(ids: [String]) async throws -> GranolaToolResult {
        detailCalls += 1
        return detailCalls == 1 ? try await base.meetings(ids: ids) : GranolaToolResult(text: "Rate limit exceeded, slow down", isError: true)
    }
    func transcriptChunks(meetingID: String, chunkIDs: [Int], version: String) async throws -> GranolaToolResult { try await base.transcriptChunks(meetingID: meetingID, chunkIDs: chunkIDs, version: version) }
    func searchTranscripts(meetingID: String, keywords: [String]) async throws -> GranolaToolResult { try await base.searchTranscripts(meetingID: meetingID, keywords: keywords) }
    func attachments(meetingID: String, ids: [String]) async throws -> GranolaToolResult { try await base.attachments(meetingID: meetingID, ids: ids) }
}

@Suite struct GranolaAttendeeTests {
    @Test func readsEmailsInEveryFrontMatterShape() {
        #expect(GranolaAttendees.emails(in: "---\nemails: Ada@Example.com\n---\n") == ["ada@example.com"])
        #expect(GranolaAttendees.emails(in: "---\nemails: [a@x.com, \"b@y.com\"]\n---\n") == ["a@x.com", "b@y.com"])
        #expect(GranolaAttendees.emails(in: "---\ntype: person\nemails:\n  - a@x.com\n  - 'b@y.com'\ncompany: Acme\n---\n- c@z.com") == ["a@x.com", "b@y.com"])
        #expect(GranolaAttendees.emails(in: "emails: a@x.com") == [])
        #expect(GranolaAttendees.emails(in: "---\nname: Ada\n---\nemails: a@x.com").isEmpty)
    }

    @Test func theFirstNoteKeepsAnAddressTwoNotesShare() {
        let index = GranolaAttendees.index(of: [("Ada", "---\nemails: a@x.com\n---\n"), ("Ada (old)", "---\nemails: [a@x.com, old@x.com]\n---\n")])
        #expect(index == ["a@x.com": "Ada", "old@x.com": "Ada (old)"])
    }
}

@Suite struct GranolaRPCTests {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    @Test func readsAPlainJSONAnswer() {
        let message = GranolaRPC.answer(in: data(#"{"jsonrpc":"2.0","id":3,"result":{"ok":true}}"#), contentType: "application/json", id: 3)
        #expect((message?["result"] as? [String: Any])?["ok"] as? Bool == true)
        #expect(GranolaRPC.answer(in: data("not json"), contentType: "application/json", id: 1) == nil)
    }

    @Test func findsTheAnswerInABatchAndInAStream() {
        let batch = #"[{"jsonrpc":"2.0","id":1,"result":{"n":1}},{"jsonrpc":"2.0","id":2,"result":{"n":2}}]"#
        #expect(((GranolaRPC.answer(in: data(batch), contentType: "application/json", id: 2))?["result"] as? [String: Any])?["n"] as? Int == 2)

        let stream = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\n\nevent: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"n\":7}}\n\n"
        let message = GranolaRPC.answer(in: data(stream), contentType: "text/event-stream; charset=utf-8", id: 7)
        #expect((message?["result"] as? [String: Any])?["n"] as? Int == 7)
    }

    @Test func joinsAnEventsDataLinesAndToleratesCRLF() {
        #expect(GranolaRPC.events(in: "data: {\"a\":\ndata: 1}\r\n\r\n: comment\n\ndata:x\n\n") == ["{\"a\":\n1}", "x"])
    }

    @Test func turnsAToolResultIntoBlocksInOrder() {
        let result = GranolaRPC.toolResult(from: ["content": [["type": "text", "text": "one"], ["type": "image", "data": "AAAA", "mimeType": "image/jpeg"], ["type": "resource", "uri": "x"], ["type": "text", "text": "two"]], "isError": true])
        #expect(result.blocks == [.text("one"), .image(data: "AAAA", mimeType: "image/jpeg"), .text("two")])
        #expect(result.text == "one\ntwo" && result.isError)
        #expect(GranolaRPC.toolResult(from: [:]) == GranolaToolResult(blocks: []))
    }
}
