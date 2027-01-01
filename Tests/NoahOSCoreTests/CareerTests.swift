import Testing
import Foundation
@testable import NoahOSCore

/// Career Discovery's settings and the Mac's side of its switch (Phase 1). The cloud's side is `cloud/test/career.test.ts`.
@Suite struct CareerTests {
    @Test func anAddressNamesTheSourceItIsInItsCanonicalForm() {
        let cases: [(String, CareerSourceKind, String, String)] = [
            ("https://boards.greenhouse.io/stripe", .greenhouse, "https://boards.greenhouse.io/stripe", "Stripe"),
            ("https://job-boards.greenhouse.io/figma/jobs/123", .greenhouse, "https://boards.greenhouse.io/figma", "Figma"),
            ("  https://boards-api.greenhouse.io/v1/boards/dropbox/jobs  ", .greenhouse, "https://boards.greenhouse.io/dropbox", "Dropbox"),
            ("https://api.lever.co/v0/postings/palantir?mode=json", .lever, "https://jobs.lever.co/palantir", "Palantir"),
            ("https://jobs.ashbyhq.com/Linear", .ashby, "https://jobs.ashbyhq.com/Linear", "Linear"),
            ("https://api.ashbyhq.com/posting-api/job-board/ramp", .ashby, "https://jobs.ashbyhq.com/ramp", "Ramp"),
            ("https://www.himalayas.app/jobs/product-designer", .himalayas, "https://himalayas.app", "Himalayas"),
            ("weworkremotely.com/categories/remote-design-jobs", .weWorkRemotely, "https://weworkremotely.com", "We Work Remotely"),
            ("https://remoteok.io/remote-dev-jobs", .remoteOK, "https://remoteok.com", "Remote OK"),
            ("https://dribbble.com/jobs?keyword=x", .dribbble, "https://dribbble.com/jobs", "Dribbble"),
            ("https://example.com/jobs/feed.xml#top", .feed, "https://example.com/jobs/feed.xml", "example.com"),
        ]
        for (text, kind, address, name) in cases {
            let parsed = CareerSource.parse(text)
            #expect(parsed?.kind == kind && parsed?.address == address && parsed?.name == name, "\(text)")
        }
    }

    @Test func anyOtherAddressNamesNoSource() {
        for text in ["https://stripe.com/jobs", "https://evil.example/boards.greenhouse.io/stripe", "http://boards.greenhouse.io/stripe", "https://boards.greenhouse.io/", "https://boards.greenhouse.io/../admin",
                     "https://boards.greenhouse.io/a b", "https://user@boards.greenhouse.io/stripe", "https://boards-api.greenhouse.io/v2/boards/x", "", "stripe", "https://jobs.lever.co.evil.example/x",
                     "https://dribbble.com/shots", "https://localhost/feed.xml", "https://127.0.0.1/feed.xml", "https://example.com:8443/feed.xml", "https://intranet/feed.xml"] {
            #expect(CareerSource.parse(text) == nil, "\(text)")
        }
    }

    @Test func aSourceIsAddedOnceWhateverItsAddressLooksLike() {
        var settings = CareerSettings()
        settings.sources = []
        let first = settings.addSource(address: "https://boards.greenhouse.io/stripe", name: "Stripe Inc")
        let again = settings.addSource(address: "job-boards.greenhouse.io/Stripe/jobs")      // the same board, spelled another way
        let notASource = settings.addSource(address: "https://stripe.com/jobs")
        let other = settings.addSource(address: "https://jobs.lever.co/palantir")
        #expect(first && !again && !notASource && other)
        #expect(settings.sources.map(\.name) == ["Stripe Inc", "Palantir"])
    }

    @Test func aNewProfileReadsTheCollectorSitesAsSourcesLikeAnyOtherAndIsOff() {
        let settings = CareerSettings()
        #expect(!settings.enabled)
        #expect(settings.sources.map(\.kind) == [.weWorkRemotely, .jobicy, .remoteOK, .himalayas, .dribbble])
        #expect(settings.evaluationLimit == 30 && settings.region == .usRemote && settings.salaryFloor == nil)
        #expect(!settings.lookingFor.isEmpty && !settings.includeTitles.isEmpty)
    }

    @Test func theSourcesAreWhatTheFileSaysAndOddEntriesAreDropped() throws {
        func decode(_ json: String) throws -> CareerSettings { try JSONDecoder().decode(CareerSettings.self, from: Data(json.utf8)) }
        let mixed = try decode(#"{"sources":[{"name":"Mine","address":"https://jobs.lever.co/acme"},{"address":"https://stripe.com/jobs"},{"name":5},"text",{"address":"jobs.lever.co/ACME"},{"address":"https://remoteok.com/x"}]}"#)
        #expect(mixed.sources.map(\.address) == ["https://jobs.lever.co/acme", "https://remoteok.com"])
        #expect(mixed.sources.first?.name == "Mine" && mixed.sources.last?.name == "Remote OK")
        #expect(try decode(#"{"sources":[]}"#).sources.isEmpty)               // all removed stays removed
        #expect(try decode(#"{"sources":"all"}"#).sources == CareerSettings.defaultSources)   // odd: the default
        #expect(try decode(#"{}"#).sources == CareerSettings.defaultSources)
    }

    @Test func aStateFileWithNoCareerSettingsKeepsTheDefaults() throws {
        let state = try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"version":1,"pins":["a.md"]}"#.utf8))
        #expect(state.career == CareerSettings())
        #expect(state.pins == ["a.md"])
    }

    @Test func oneOddEntryNeverResetsTheOthers() throws {
        let json = #"{"career":{"enabled":true,"lookingFor":5,"keywords":["AI"],"region":"moon","salaryFloor":-3,"evaluationLimit":9000,"sources":"all"}}"#
        let state = try JSONDecoder().decode(WorkspaceState.self, from: Data(json.utf8))
        #expect(state.career.enabled)
        #expect(state.career.keywords == ["AI"])
        #expect(state.career.lookingFor == CareerSettings.defaultLookingFor)
        #expect(state.career.region == .usRemote)
        #expect(state.career.salaryFloor == nil)
        #expect(state.career.evaluationLimit == 100)
        #expect(state.career.sources == CareerSettings.defaultSources)
    }

    /// The switch was thrown away on its way to the file: a save starts from what the file holds and takes over only the blocks it merges, and this was not one.
    @Test func aChangeToTheCareerSettingsIsKeptWhenItIsWrittenOverTheFile() {
        let base = WorkspaceState()
        var local = base
        local.career.enabled = true
        local.career.keywords = ["AI"]
        #expect(WorkspaceState.merged(base: base, local: local, remote: base).career == local.career)
        // Another device changed something else meanwhile: the change is still this device's, and theirs is kept.
        var remote = base
        remote.pins = ["a.md"]
        let both = WorkspaceState.merged(base: base, local: local, remote: remote)
        #expect(both.career.enabled && both.pins == ["a.md"])
        // This device changed nothing of it: another device's change to it is taken up.
        var other = base
        other.career.salaryFloor = 200_000
        #expect(WorkspaceState.merged(base: base, local: base, remote: other).career.salaryFloor == 200_000)
    }

    @Test func settingsSurviveTheStateFile() throws {
        var state = WorkspaceState()
        state.career.enabled = true
        state.career.salaryFloor = 180_000
        state.career.blockedCompanies = ["Acme"]
        state.career.region = .anyRemote
        state.career.addSource(address: "https://jobs.ashbyhq.com/linear")
        let back = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(back.career == state.career)
    }

    // MARK: What the cloud is told

    final class Cloud: CloudTransport, @unchecked Sendable {
        private(set) var sent: [(operation: String, body: JSONValue)] = []
        var status = 200
        func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
            sent.append((operation, try JSONDecoder().decode(JSONValue.self, from: body)))
            if operation == "career-run" { return (status, Data(#"{"skipped":null,"ms":900,"found":3,"added":2,"updated":1,"sources":[]}"#.utf8)) }
            let answer = #"{"ok":true,"enabled":\#(operation == "career-settings" && sent.last?.body["settings"]?["enabled"]?.bool == true),"updatedAt":null,"lastRunAt":null,"watching":2,"roles":7,"sources":[{"kind":"jobicy","address":"https://jobicy.com","name":"Jobicy","checkedAt":null,"ok":false,"error":"The site answered 503.","listings":0}]}"#
            return (status, Data(answer.utf8))
        }
    }

    @Test func whileTheFeatureIsOffTheCloudIsToldOnlyThat() async throws {
        let cloud = Cloud()
        var settings = CareerSettings()
        settings.lookingFor = "Something personal."
        let status = try await CareerSync(transport: cloud).push(settings)
        #expect(cloud.sent.count == 1 && cloud.sent[0].operation == "career-settings")
        #expect(cloud.sent[0].body == .object(["settings": .object(["enabled": .bool(false)])]))
        #expect(!status.enabled)
    }

    @Test func whileItIsOnTheCloudGetsTheProfile() async throws {
        let cloud = Cloud()
        var settings = CareerSettings()
        settings.enabled = true
        settings.salaryFloor = 150_000
        settings.addSource(address: "https://jobs.ashbyhq.com/linear", name: "Linear")
        let status = try await CareerSync(transport: cloud).push(settings)
        let sent = try #require(cloud.sent.first?.body["settings"])
        #expect(sent["enabled"]?.bool == true)
        #expect(sent["lookingFor"]?.string == settings.lookingFor)
        #expect(sent["salaryFloor"]?.int == 150_000)
        #expect(sent["evaluationLimit"]?.int == 30)
        #expect(sent["sources"]?.array?.count == 6)
        #expect(sent["sources"]?.array?.first?["address"]?.string == "https://weworkremotely.com")
        #expect(sent["sources"]?.array?.last?["address"]?.string == "https://jobs.ashbyhq.com/linear" && sent["sources"]?.array?.last?["name"]?.string == "Linear")
        #expect(status.enabled)
    }

    @Test func runningNowAsksTheCloudToLookAndReadsWhatItFound() async throws {
        let cloud = Cloud()
        let run = try await CareerSync(transport: cloud).runNow()
        #expect(cloud.sent[0].operation == "career-run" && cloud.sent[0].body == .object([:]))
        #expect(run.skipped == nil && run.found == 3 && run.added == 2)
    }

    @Test func statusAsksForNothingAndReadsWhatTheCloudSays() async throws {
        let cloud = Cloud()
        let status = try await CareerSync(transport: cloud).status()
        #expect(cloud.sent[0].operation == "career-status" && cloud.sent[0].body == .object([:]))
        #expect(status.watching == 2 && status.lastRunAt == nil && status.roles == 7)
        #expect(status.sources.first?.ok == false && status.sources.first?.error == "The site answered 503." && status.sources.first?.id == "https://jobicy.com")
    }

    @Test func aRefusalSaysWhy() async {
        let cloud = Cloud()
        cloud.status = 401
        await #expect(throws: CloudError.self) { try await CareerSync(transport: cloud).status() }
        cloud.status = 503
        do { _ = try await CareerSync(transport: cloud).status() } catch { #expect((error as? CloudError)?.message.contains("switched off") == true) }
    }
}

@Suite struct CareerModelStatusTests {
    private func decode(_ json: String) throws -> CareerStatus {
        try JSONDecoder().decode(CareerStatus.self, from: Data(json.utf8))
    }

    @Test func theStatusReadsWhatTheCloudSaysOfTheModelAndNothingIsRequiredOfAnOlderCloud() throws {
        let old = try decode(#"{"ok":true,"enabled":true,"updatedAt":null,"lastRunAt":null,"watching":2,"sources":[]}"#)
        #expect(old.model == nil)
        let now = try decode(#"{"ok":true,"enabled":true,"updatedAt":null,"lastRunAt":null,"watching":2,"roles":3,"sources":[],"model":{"configured":true,"name":"gpt-5.4-nano","calls":12,"costUsd":0.0312,"limitReached":false}}"#)
        #expect(now.model == CareerModelStatus(configured: true, name: "gpt-5.4-nano", calls: 12, costUsd: 0.0312, limitReached: false))
    }

    @Test func theLineSaysThatTheModelIsOnWithThisMonthsUseOrWhyItIsOff() {
        #expect(CareerModelStatus(configured: false, name: nil, calls: 0, costUsd: 0, limitReached: false).line == "Off: no key")
        #expect(CareerModelStatus(configured: true, name: "gpt-5.4-nano", calls: 0, costUsd: 0, limitReached: false).line == "gpt-5.4-nano")
        #expect(CareerModelStatus(configured: true, name: "gpt-5.4-nano", calls: 1, costUsd: 0.0004, limitReached: false).line == "gpt-5.4-nano, 1 call, under $0.01 this month")
        #expect(CareerModelStatus(configured: true, name: "gpt-5.4-nano", calls: 12, costUsd: 0.0312, limitReached: false).line == "gpt-5.4-nano, 12 calls, $0.03 this month")
        #expect(CareerModelStatus(configured: true, name: "gpt-5.4-mini", calls: 400, costUsd: 5, limitReached: true).line == "Off: limit reached, 400 calls, $5.00 this month")
    }
}
