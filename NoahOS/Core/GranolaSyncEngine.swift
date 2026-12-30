import Foundation

/// Granola's tools, as the sync uses them. The real one speaks to Granola's MCP server; tests and the debug build answer
/// from memory. A tool that is refused because the sign-in is no good throws `GranolaReconnectNeeded`.
nonisolated protocol GranolaTools: Sendable {
    func listMeetings(_ range: GranolaTimeRange) async throws -> String
    func meetings(ids: [String]) async throws -> GranolaToolResult
    func transcriptChunks(meetingID: String, chunkIDs: [Int], version: String) async throws -> GranolaToolResult
    func searchTranscripts(meetingID: String, keywords: [String]) async throws -> GranolaToolResult
    func attachments(meetingID: String, ids: [String]) async throws -> GranolaToolResult
}

nonisolated struct GranolaSyncRequest: Sendable {
    var root: URL
    var settings: GranolaSettings
    /// The Sync button, which refreshes notes that are already there; an automatic sync leaves them alone.
    var manual: Bool
    var identity: GranolaAccountIdentity
    var identityConfirmed: Bool
    /// Notes by the email they list for a person (lowercased), so an attendee is linked to the note about them.
    var attendeeLinks: [String: String]
}

nonisolated struct GranolaInsertedNote: Equatable, Sendable {
    /// Workspace-relative path.
    var path: String
    /// What starts folded in it (`FoldableHeading.key`s).
    var foldedHeadingKeys: [String]
}

nonisolated struct GranolaSyncOutcome: Sendable {
    var report: GranolaSyncReport
    /// The notes this sync created.
    var insertedNotes: [GranolaInsertedNote] = []
    /// The account matched a meeting Granola left unlabelled, so its identity can be trusted from now on.
    var identityMatched = false
}

/// One sync: asks Granola for the meetings in the time range and writes each one as a note, with its transcript and screenshots.
/// What it keeps between syncs is only what avoids asking again for the same things.
nonisolated final class GranolaSyncEngine: @unchecked Sendable {
    typealias Pause = @Sendable (Double) async -> Void

    private let pause: Pause
    private let log: @Sendable (String) -> Void
    // Remembered so a sync does not download them again: blank or thumbnail captures are dropped, failures count as unavailable.
    private var skippedAttachments = Set<String>()
    private var failedAttachments = Set<String>()
    private var placementRetried = Set<String>()

    private static let transcriptMaxPages = 100
    private static let detailBatchSize = 10

    init(pause: @escaping Pause = { ms in try? await Task.sleep(nanoseconds: UInt64(ms * 1_000_000)) }, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.pause = pause; self.log = log
    }

    /// Shared across one sync so a plan or throttle refusal stops asking for the rest of the run instead of failing once per meeting.
    private final class Run {
        var transcriptsStopped = false
        var screenshotsStopped = false
        var saved: [String: GranolaMeetingFiles.SavedScreenshot]
        init(saved: [String: GranolaMeetingFiles.SavedScreenshot]) { self.saved = saved }
    }

    private struct Media {
        var transcript: String
        var screenshots: [GranolaScreenshot]
        var transcriptMissing: Bool
        var shortfall: GranolaScreenshotShortfall
    }

    // MARK: Sync

    func sync(_ request: GranolaSyncRequest, using tools: GranolaTools) async throws -> GranolaSyncOutcome {
        let files = GranolaMeetingFiles(root: request.root, folder: request.settings.folderPath)
        let listed = GranolaPayload.meetings(in: try await tools.listMeetings(request.settings.timeRange))
        guard !listed.isEmpty else { return GranolaSyncOutcome(report: .empty("No meetings found in Granola.")) }

        let preserveLocalEdits = !request.manual
        var index = files.index()
        let (pending, resolvedWithoutFetch) = meetingsNeedingDetails(listed, preserveLocalEdits: preserveLocalEdits, index: index, files: files)
        let (fetched, detailsRateLimited) = try await fetchDetails(of: pending, tools: tools)
        // Oldest first, so notes are written (and so ordered by modified date) in the order the meetings happened.
        let details = GranolaPayload.carryingListingFields(fetched, from: listed).enumerated()
            .sorted { (GranolaMeetingDate.parse($0.element.date)?.timestamp ?? .infinity, $0.offset) < (GranolaMeetingDate.parse($1.element.date)?.timestamp ?? .infinity, $1.offset) }
            .map(\.element)
        if details.isEmpty, !detailsRateLimited, !pending.isEmpty { log("Granola listed \(listed.count) meetings but returned details for none of them.") }

        let owners = GranolaOwnerIdentities(request.identity)
        // A listed meeting that already has a note was imported as the account's own by an earlier sync, which settles who the
        // account is as well as a match would: an automatic sync skips those, so nothing else would ever confirm it.
        let confirmed = request.identityConfirmed || listed.contains { index.byMeetingID[$0.id] != nil }
        let (verdicts, ownerFilterState) = GranolaOwnership.resolve(details, identities: owners, identityConfirmed: confirmed)
        if ownerFilterState != .applied {
            log("Granola did not label \(verdicts.filter { $0 == .unknown }.count) of \(details.count) meetings and the account identity could not settle them (\(ownerFilterState)); holding those back.")
        }

        let run = Run(saved: files.savedScreenshots())
        var outcome = GranolaSyncOutcome(report: GranolaSyncReport(), identityMatched: verdicts.contains(.owned))
        var inserted = 0, updated = 0, skipped = resolvedWithoutFetch, failed = 0, undated = 0, unknownOwner = 0

        for (position, meeting) in details.enumerated() {
            try Task.checkCancellation()
            do {
                guard Self.shouldImport(meeting) else { skipped += 1; continue }
                let verdict = verdicts[position]
                if verdict == .notOwned || (verdict == .unknown && ownerFilterState != .applied) { skipped += 1; continue }
                guard let date = GranolaMeetingDate.parse(meeting.date) else {
                    undated += 1; skipped += 1
                    log("Granola returned no usable meeting date for \(meeting.id); skipping it.")
                    continue
                }
                let result = try await write(meeting, date: date, request: request, files: files, index: &index, preserveLocalEdits: preserveLocalEdits, tools: tools, run: run)
                switch result {
                case .skipped: skipped += 1
                case .inserted(let note): inserted += 1; outcome.insertedNotes.append(note)
                case .updated: updated += 1
                }
                if verdict == .unknown, ownerFilterState == .applied, result != .skipped {
                    unknownOwner += 1
                    log("Granola listed no participants for \"\(meeting.title)\"; imported it without an owner check.")
                }
            } catch is CancellationError { throw CancellationError()
            } catch let error as GranolaReconnectNeeded { throw error
            } catch {
                failed += 1
                log("Granola meeting sync failed: \(error.localizedDescription)")
            }
        }

        outcome.report = .make(inserted: inserted, updated: updated, skipped: skipped, failed: failed,
                               unknownOwner: unknownOwner, undated: undated, ownerFilterState: ownerFilterState, detailsRateLimited: detailsRateLimited)
        return outcome
    }

    /// Meetings someone else recorded need nothing fetched; with local edits kept, neither do notes that are already there.
    private func meetingsNeedingDetails(_ listed: [GranolaMeetingSummary], preserveLocalEdits: Bool, index: GranolaMeetingFiles.NoteIndex, files: GranolaMeetingFiles) -> (pending: [GranolaMeetingSummary], resolvedWithoutFetch: Int) {
        var pending: [GranolaMeetingSummary] = []
        var resolved = 0
        for meeting in listed {
            if meeting.capturedByMe == false { resolved += 1; continue }
            if preserveLocalEdits, let path = index.byMeetingID[meeting.id],
               GranolaNoteBuilder.placement(existing: files.read(path)?.text ?? "", preservingLocalEdits: true) == .skippedExisting {
                resolved += 1; continue
            }
            pending.append(meeting)
        }
        return (pending, resolved)
    }

    private func fetchDetails(of listed: [GranolaMeetingSummary], tools: GranolaTools) async throws -> (meetings: [GranolaMeetingSummary], rateLimited: Bool) {
        let ids = listed.map(\.id)
        var detailed: [GranolaMeetingSummary] = []
        for start in stride(from: 0, to: ids.count, by: Self.detailBatchSize) {
            try Task.checkCancellation()
            let batch = try await detailBatch(Array(ids[start..<min(start + Self.detailBatchSize, ids.count)]), tools: tools)
            if batch.rateLimited {
                log("Granola is rate limiting meeting details; stopping after \(detailed.count) of \(ids.count) meetings. Later syncs pick up more as the limit recovers.")
                return (detailed, true)
            }
            detailed += batch.meetings
        }
        return (detailed, false)
    }

    private func detailBatch(_ ids: [String], tools: GranolaTools) async throws -> (meetings: [GranolaMeetingSummary], rateLimited: Bool) {
        let (response, throttled) = try await GranolaRetry.throttled(.details, pause: pause, throttle: { (candidate: GranolaToolResult) -> String? in
            GranolaPayload.meetings(in: candidate.text).isEmpty && GranolaTranscript.isRateLimit(candidate.text) ? candidate.text : nil
        }, request: { try await tools.meetings(ids: ids) })
        if throttled { return ([], true) }
        let meetings = GranolaPayload.meetings(in: response.text)
        if meetings.isEmpty { log("Granola returned no meeting details for \(ids.count) ids\(response.isError ? " (tool reported an error)" : ""): \(Self.summarize(response.text))") }
        return (meetings, false)
    }

    private static func shouldImport(_ meeting: GranolaMeetingSummary) -> Bool {
        let summary = meeting.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!summary.isEmpty && summary != "No summary") || !meeting.privateNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func summarize(_ text: String) -> String {
        let collapsed = GranolaText.collapseWhitespace(text)
        return collapsed.isEmpty ? "(empty response)" : collapsed.count > 300 ? String(collapsed.prefix(300)) + "…" : collapsed
    }

    // MARK: One meeting

    private enum Written: Equatable { case skipped, inserted(GranolaInsertedNote), updated }

    private func write(_ listing: GranolaMeetingSummary, date: GranolaMeetingDate, request: GranolaSyncRequest, files: GranolaMeetingFiles, index: inout GranolaMeetingFiles.NoteIndex,
                       preserveLocalEdits: Bool, tools: GranolaTools, run: Run) async throws -> Written {
        let meeting = Self.normalized(listing)
        let existingPath = index.byMeetingID[meeting.id]
        let existing = existingPath.flatMap { files.read($0) }
        if GranolaNoteBuilder.placement(existing: existing?.text ?? "", preservingLocalEdits: preserveLocalEdits) == .skippedExisting { return .skipped }

        let path = existingPath ?? files.newPath(title: meeting.title, meetingID: meeting.id, isoDate: date.isoDate, occupied: &index.occupied)
        let media = try await media(for: meeting, notePath: path, existing: existing?.text ?? "", identity: request.identity, files: files, tools: tools, run: run)
        let attendees = meeting.participants.compactMap { Self.attendeeName($0, links: request.attendeeLinks) }
        let content = GranolaNoteBuilder.note(GranolaMeetingNoteInput(
            meetingID: meeting.id, granolaURL: "https://notes.granola.ai/d/\(meeting.id)", date: date.isoDate, startTime: date.startTime, attendees: attendees,
            privateNotes: meeting.privateNotes, summary: meeting.summary, transcript: media.transcript, screenshots: media.screenshots,
            transcriptMissing: media.transcriptMissing, screenshotShortfall: media.shortfall))

        try files.write(content, to: path, replacing: existing?.state, created: date.timestamp.map { Date(timeIntervalSince1970: $0 / 1000) })
        if existing == nil {
            index.byMeetingID[meeting.id] = path
            return .inserted(GranolaInsertedNote(path: path, foldedHeadingKeys: GranolaNoteBuilder.foldedHeadingKeys(in: content)))
        }
        return .updated
    }

    private static func normalized(_ meeting: GranolaMeetingSummary) -> GranolaMeetingSummary {
        var m = meeting
        m.title = GranolaText.decodeEntities(m.title)
        m.date = GranolaText.decodeEntities(m.date)
        m.privateNotes = GranolaText.decodeEntities(m.privateNotes)
        m.summary = GranolaText.decodeEntities(m.summary)
        m.participants = m.participants.map { GranolaParticipant(name: GranolaText.decodeEntities($0.name), email: GranolaText.decodeEntities($0.email), organization: GranolaText.decodeEntities($0.organization), isCreator: $0.isCreator) }
        return m
    }

    /// `[[Their note]]` when a note lists the attendee's email, otherwise their name as written.
    private static func attendeeName(_ participant: GranolaParticipant, links: [String: String]) -> String? {
        if !participant.email.isEmpty, let note = links[participant.email.lowercased()] { return "[[\(note)]]" }
        let name = (participant.name.isEmpty ? participant.email : participant.name).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    // MARK: Transcript and screenshots

    private func media(for meeting: GranolaMeetingSummary, notePath: String, existing: String, identity: GranolaAccountIdentity, files: GranolaMeetingFiles, tools: GranolaTools, run: Run) async throws -> Media {
        let listings = try await attachmentListings(for: meeting, tools: tools)
        let screenshots = try await screenshots(of: meeting.id, listings: listings, files: files, tools: tools, run: run)
        let stored = GranolaNoteBuilder.transcriptSection(of: existing)
        // Screenshots left in their own section may only have lacked a usable timeline, so each meeting gets one more
        // placement attempt per session.
        let storedLoose = placementRetried.contains(meeting.id) ? GranolaNoteBuilder.screenshotsSection(of: existing) : ""
        let storedHasEverything = GranolaNoteBuilder.isCurrentTranscript(stored)
            && screenshots.allSatisfy { GranolaNoteBuilder.isEmbedded(stored, $0) || GranolaNoteBuilder.isEmbedded(storedLoose, $0) }
        if !storedHasEverything { placementRetried.insert(meeting.id) }
        let (transcript, placed) = storedHasEverything
            ? (stored, Self.placed(in: stored, screenshots))
            : try await transcriptMarkdown(for: meeting, screenshots: screenshots, stored: stored, identity: identity, tools: tools, run: run)

        let skipped = listings.filter { skippedAttachments.contains($0.id) }.count
        let expected = max(listings.count, meeting.attachmentCount) - skipped
        let saved = screenshots.count
        return Media(transcript: transcript, screenshots: screenshots.filter { !placed.contains($0.id) }, transcriptMissing: transcript.isEmpty,
                     shortfall: saved >= expected ? .none : saved == 0 ? .all : .some)
    }

    private static func placed(in transcript: String, _ screenshots: [GranolaScreenshot]) -> Set<String> {
        Set(screenshots.filter { GranolaNoteBuilder.isEmbedded(transcript, $0) }.map(\.id))
    }

    private func transcriptMarkdown(for meeting: GranolaMeetingSummary, screenshots: [GranolaScreenshot], stored: String, identity: GranolaAccountIdentity, tools: GranolaTools, run: Run) async throws -> (String, Set<String>) {
        if !run.transcriptsStopped {
            let result = try await transcript(of: meeting.id, tools: tools)
            if result.rateLimited || result.planBlocked {
                run.transcriptsStopped = true
                log("Granola \(result.planBlocked ? "does not allow transcripts on this plan" : "is rate limiting transcripts"); skipping them for the rest of this sync.")
            }
            if !result.passages.isEmpty {
                let passages = screenshots.isEmpty ? result.passages : try await anchoredToClock(result.passages, meetingID: meeting.id, tools: tools)
                let rendered = GranolaNoteBuilder.renderTranscript(passages, screenshots: screenshots, names: Self.speakerNames(for: meeting, identity: identity))
                return (rendered.markdown, rendered.placedIDs)
            }
        }
        // A failed fetch must not blank a transcript an earlier sync already saved.
        return GranolaTranscript.isReusable(stored) ? (stored, Self.placed(in: stored, screenshots)) : ("", [])
    }

    private static func speakerNames(for meeting: GranolaMeetingSummary, identity: GranolaAccountIdentity) -> GranolaSpeakerNames {
        let ownEmail = identity.email.lowercased()
        let others = meeting.participants.filter { !$0.isCreator && (ownEmail.isEmpty || $0.email.lowercased() != ownEmail) }
        return GranolaSpeakerNames(me: identity.name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "", soleOther: others.count == 1 ? others[0].name : "")
    }

    /// Chunk reads time each turn from the transcript's start, while screenshots carry clock times; one transcript search
    /// supplies the start to bridge them.
    private func anchoredToClock(_ passages: [GranolaTranscriptPassage], meetingID: String, tools: GranolaTools) async throws -> [GranolaTranscriptPassage] {
        guard passages.contains(where: { $0.time == nil && $0.offsetMs != nil }) else { return passages }
        do {
            let result = try await tools.searchTranscripts(meetingID: meetingID, keywords: GranolaTranscript.anchorKeywords(in: passages))
            if let start = GranolaTranscript.estimatedStart(of: passages, from: GranolaTranscript.searchHits(in: result.text)) { return GranolaTranscript.anchored(passages, to: start) }
            log("Could not anchor the transcript of \(meetingID) to clock time")
        } catch let error as GranolaReconnectNeeded { throw error
        } catch is CancellationError { throw CancellationError()
        } catch { log("Could not anchor the transcript of \(meetingID) to clock time: \(error.localizedDescription)") }
        return passages
    }

    private func transcript(of meetingID: String, tools: GranolaTools) async throws -> GranolaTranscriptResult {
        var passages: [GranolaTranscriptPassage] = []
        var next: Int? = 0
        var version = ""
        var pageIndex = 0
        while let start = next, pageIndex < Self.transcriptMaxPages {
            let page = try await transcriptPage(meetingID, chunkIDs: Array(start..<(start + GranolaTranscript.chunksPerCall)), version: version, tools: tools)
            if !page.result.unavailableReason.isEmpty { return page.result }
            passages += page.result.passages
            if !page.version.isEmpty { version = page.version }
            next = page.nextChunkID.flatMap { $0 > start ? $0 : nil }
            pageIndex += 1
        }
        return GranolaTranscriptResult(passages: passages)
    }

    private func transcriptPage(_ meetingID: String, chunkIDs: [Int], version: String, tools: GranolaTools) async throws -> GranolaTranscriptPage {
        try await GranolaRetry.throttled(.transcript, pause: pause, onRetry: { [log] wait in log("Granola throttled the transcript for \(meetingID); retrying in \(Int((wait / 1000).rounded()))s") },
                                         throttle: { (page: GranolaTranscriptPage) -> String? in page.result.rateLimited ? page.result.unavailableReason : nil },
                                         request: { try await self.transcriptPageOnce(meetingID, chunkIDs: chunkIDs, version: version, tools: tools) }).result
    }

    private func transcriptPageOnce(_ meetingID: String, chunkIDs: [Int], version: String, tools: GranolaTools) async throws -> GranolaTranscriptPage {
        do {
            let result = try await tools.transcriptChunks(meetingID: meetingID, chunkIDs: chunkIDs, version: version)
            let page = GranolaTranscript.parseChunks(result.text, isError: result.isError)
            if !page.result.unavailableReason.isEmpty, !page.result.rateLimited { log("Granola declined the transcript for \(meetingID): \(page.result.unavailableReason)") }
            return page
        } catch let error as GranolaReconnectNeeded { throw error
        } catch is CancellationError { throw CancellationError()
        } catch {
            let result = GranolaTranscript.unavailable(error.localizedDescription)
            if !result.rateLimited, !result.planBlocked { log("Granola transcript fetch failed for \(meetingID): \(error.localizedDescription)") }
            return GranolaTranscriptPage(result: result, nextChunkID: nil, version: "")
        }
    }

    /// `get_meetings` lists at most 20 attachments per meeting when it returns several meetings, so a meeting with more is
    /// asked for again on its own.
    private func attachmentListings(for meeting: GranolaMeetingSummary, tools: GranolaTools) async throws -> [GranolaAttachmentListing] {
        guard meeting.attachments.count < meeting.attachmentCount else { return meeting.attachments }
        do {
            let single = try await detailBatch([meeting.id], tools: tools).meetings.first { $0.id == meeting.id }
            if let single, single.attachments.count > meeting.attachments.count { return single.attachments }
        } catch let error as GranolaReconnectNeeded { throw error
        } catch is CancellationError { throw CancellationError()
        } catch { log("Could not list every screenshot for \(meeting.id): \(error.localizedDescription)") }
        return meeting.attachments
    }

    private func screenshots(of meetingID: String, listings: [GranolaAttachmentListing], files: GranolaMeetingFiles, tools: GranolaTools, run: Run) async throws -> [GranolaScreenshot] {
        let missing = listings.map(\.id).filter { run.saved[GranolaScreenshots.shortID($0)] == nil && !skippedAttachments.contains($0) && !failedAttachments.contains($0) }
        if !missing.isEmpty, !run.screenshotsStopped { try await downloadScreenshots(meetingID, ids: missing, files: files, tools: tools, run: run) }

        var known: [String: Double] = [:]
        for listing in listings { if let saved = run.saved[GranolaScreenshots.shortID(listing.id)] { known[listing.id] = saved.capturedAt } }
        let times = GranolaScreenshots.captureTimes(listings: listings, known: known)
        return listings.compactMap { listing in
            run.saved[GranolaScreenshots.shortID(listing.id)].map { GranolaScreenshot(id: listing.id, capturedAt: times[listing.id], fileName: $0.fileName) }
        }
    }

    private func downloadScreenshots(_ meetingID: String, ids: [String], files: GranolaMeetingFiles, tools: GranolaTools, run: Run) async throws {
        var queue = ids.map { (id: $0, alone: false) }
        while !queue.isEmpty, !run.screenshotsStopped {
            try Task.checkCancellation()
            let batch = Array(queue.prefix(queue[0].alone ? 1 : GranolaScreenshots.batchSize))
            queue.removeFirst(batch.count)
            let batchIDs = batch.map(\.id)

            let outcome: (result: GranolaToolResult, throttled: Bool)
            do {
                outcome = try await GranolaRetry.throttled(.attachments, pause: pause, throttle: { (candidate: GranolaToolResult) -> String? in
                    candidate.isError && GranolaTranscript.isRateLimit(candidate.text) ? candidate.text : nil
                }, request: { try await tools.attachments(meetingID: meetingID, ids: batchIDs) })
            } catch let error as GranolaReconnectNeeded { throw error
            } catch is CancellationError { throw CancellationError()
            } catch { log("Granola screenshot download failed for \(meetingID): \(error.localizedDescription)"); return }

            let response = GranolaScreenshots.parseResponse(outcome.result.blocks)
            if response.received.isEmpty, outcome.result.isError {
                if outcome.throttled || GranolaTranscript.isPlanRefusal(outcome.result.text) { run.screenshotsStopped = true }
                log("Granola declined screenshots for \(meetingID): \(Self.summarize(outcome.result.text))")
                return
            }

            var answered = Set<String>()
            for attachment in response.received {
                answered.insert(attachment.id)
                if attachment.lowQuality { skippedAttachments.insert(attachment.id) }
                else if let capturedAt = attachment.capturedAt { save(attachment, capturedAt: capturedAt, files: files, run: run) }
                else { failedAttachments.insert(attachment.id) }
            }
            // A capture too large to share a response gets one more try on its own.
            for entry in batch where !answered.contains(entry.id) {
                if !entry.alone, response.leftOutIDs.contains(entry.id) { queue.append((entry.id, true)) } else { failedAttachments.insert(entry.id) }
            }
        }
    }

    private func save(_ attachment: GranolaReceivedAttachment, capturedAt: Double, files: GranolaMeetingFiles, run: Run) {
        let name = GranolaScreenshots.fileName(attachmentID: attachment.id, capturedAt: capturedAt, mimeType: attachment.mimeType)
        guard let data = Data(base64Encoded: attachment.data, options: .ignoreUnknownCharacters) else { failedAttachments.insert(attachment.id); return }
        do {
            let saved = try files.saveScreenshot(data, named: name, capturedAt: capturedAt)
            run.saved[GranolaScreenshots.shortID(attachment.id)] = GranolaMeetingFiles.SavedScreenshot(fileName: saved, capturedAt: capturedAt)
        } catch {
            failedAttachments.insert(attachment.id)
            log("Could not save Granola screenshot \(name): \(error.localizedDescription)")
        }
    }
}
