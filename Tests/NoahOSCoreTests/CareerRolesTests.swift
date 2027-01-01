import Testing
import Foundation
@testable import NoahOSCore

/// The roles Career Discovery found, as the apps read them and act on them (Phase 4). The cloud's side is `cloud/test/career-roles.test.ts`.
@Suite struct CareerRolesTests {
    private func role(_ id: String, priority: CareerPriority? = nil, found: String = "2027-01-01T06:41:00Z", listed: Bool = true, seen: Bool = false, state: CareerUserState = .open,
                      company: String = "Acme", title: String = "Product Designer", fit: String? = nil) -> CareerRole {
        CareerRole(id: id, company: company, title: title, url: "https://example.com/\(id)", firstSeenAt: found, priority: priority, fitSummary: fit, listed: listed, seen: seen, userState: state)
    }

    @Test func aRoleIsReadAsTheCloudSaysItAndOneOddValueNeverLosesIt() throws {
        let json = #"{"id":"a","type":"job","company":"Linear","title":"Staff Product Designer","url":"https://example.com/a","applyUrl":null,"location":"North America","eligibility":"eligible","salaryText":"$220k","postedAt":null,"firstSeenAt":"2027-01-01T00:00:00.000Z","priority":"High","fitSummary":"A staff role.","caveats":null,"listed":true,"seen":false,"userState":"open"}"#
        let r = try JSONDecoder().decode(CareerRole.self, from: Data(json.utf8))
        #expect(r.company == "Linear" && r.priority == .high && r.eligibility == .eligible && r.fitSummary == "A staff role." && r.caveats == nil && r.userState == .open)
        #expect(r.foundDate == CareerDate.parse("2027-01-01T00:00:00Z"))
        let odd = try JSONDecoder().decode(CareerRole.self, from: Data(#"{"id":"b","company":"X","title":"Y","url":"https://x.test","priority":"Urgent","eligibility":"maybe","userState":"archived","seen":"yes"}"#.utf8))
        #expect(odd.priority == nil && odd.eligibility == .unclear && odd.userState == .open && !odd.seen && odd.listed)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(CareerRole.self, from: Data(#"{"id":"c"}"#.utf8)) }
    }

    @Test func onlyAnHTTPSPostingCanBeOpened() {
        #expect(role("a").link?.absoluteString == "https://example.com/a")
        var plain = role("b"); plain.url = "http://example.com/b"
        #expect(plain.link == nil)
        var script = role("c"); script.url = "javascript:alert(1)"
        #expect(script.link == nil)
    }

    @Test func eachFilterHasTheRolesTheCloudGivesIt() {
        let all = [role("new"), role("seen", seen: true), role("gone", listed: false), role("saved", state: .saved), role("savedgone", listed: false, state: .saved), role("no", state: .dismissed)]
        func ids(_ f: CareerFilter) -> [String] { all.filter { $0.matches(f) }.map(\.id) }
        #expect(ids(.new) == ["new"])
        #expect(ids(.open) == ["new", "seen"])
        #expect(ids(.saved) == ["saved", "savedgone"])
        #expect(ids(.dismissed) == ["no"])
        #expect(CareerCounts(of: all) == CareerCounts(new: 1, open: 2, saved: 2, dismissed: 1))
    }

    @Test func aListIsTheStrongestFirstThenTheNewestAndIsSearchedByCompanyTitleAndFit() {
        let all = [role("low", priority: .low), role("none"), role("highOld", priority: .high, found: "2027-01-01T01:00:00Z"), role("highNew", priority: .high, found: "2027-01-01T05:00:00Z"), role("med", priority: .medium, company: "Ramp", fit: "Works close to engineering.")]
        #expect(CareerRoles.local(all, filter: .new).roles.map(\.id) == ["highNew", "highOld", "med", "low", "none"])
        #expect(CareerRoles.local(all, filter: .new, search: "RAMP").roles.map(\.id) == ["med"])
        #expect(CareerRoles.local(all, filter: .new, search: "engineering").roles.map(\.id) == ["med"])
        #expect(CareerRoles.local(all, filter: .new, search: "nothing like it").roles.isEmpty)
        #expect(CareerRoles.local(all, filter: .saved).counts == CareerCounts(new: 5, open: 5))
    }

    @Test func theCountsFollowARoleThatChanges() {
        let a = role("a"), b = role("b", seen: true)
        var counts = CareerCounts(of: [a, b])
        #expect(counts == CareerCounts(new: 1, open: 2))
        var saved = a; saved.userState = .saved; saved.seen = true
        counts.replace(a, with: saved)
        #expect(counts == CareerCounts(new: 0, open: 1, saved: 1))
        var dismissed = saved; dismissed.userState = .dismissed
        counts.replace(saved, with: dismissed)
        #expect(counts == CareerCounts(new: 0, open: 1, saved: 0, dismissed: 1))
        counts.replace(dismissed, with: a)
        #expect(counts == CareerCounts(new: 1, open: 2))
    }

    // MARK: What the cloud is asked

    final class Cloud: CloudTransport, @unchecked Sendable {
        private(set) var sent: [(operation: String, body: JSONValue)] = []
        var status = 200
        var answer = "{}"
        func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
            sent.append((operation, try JSONDecoder().decode(JSONValue.self, from: body)))
            return (status, Data(answer.utf8))
        }
    }

    @Test func theListIsAskedForByFilterAndSearchAndReadWithItsCounts() async throws {
        let cloud = Cloud()
        cloud.answer = #"{"roles":[{"id":"a","company":"Linear","title":"Designer","url":"https://example.com/a","listed":true,"seen":false,"userState":"open"}],"counts":{"new":1,"open":3,"saved":2,"dismissed":0}}"#
        let list = try await CareerSync(transport: cloud).roles(.saved, search: "linear")
        #expect(cloud.sent[0].operation == "career-roles")
        #expect(cloud.sent[0].body == .object(["filter": .string("saved"), "search": .string("linear")]))
        #expect(list.roles.map(\.id) == ["a"] && list.counts == CareerCounts(new: 1, open: 3, saved: 2, dismissed: 0))
    }

    @Test func seeingSavingAndDeletingSayOnlyWhatIsNeeded() async throws {
        let cloud = Cloud()
        let sync = CareerSync(transport: cloud)
        cloud.answer = #"{"counts":{"new":0,"open":2,"saved":0,"dismissed":0}}"#
        let counts = try await sync.markSeen(["a", "b"])
        #expect(cloud.sent[0].operation == "career-seen" && cloud.sent[0].body == .object(["ids": .array([.string("a"), .string("b")])]))
        #expect(counts == CareerCounts(new: 0, open: 2))

        cloud.answer = #"{"role":{"id":"a","company":"Linear","title":"Designer","url":"https://example.com/a","listed":true,"seen":true,"userState":"dismissed"},"counts":{"new":0,"open":1,"saved":0,"dismissed":1}}"#
        let acted = try await sync.act(on: "a", .dismissed)
        #expect(cloud.sent[1].operation == "career-act" && cloud.sent[1].body == .object(["id": .string("a"), "state": .string("dismissed")]))
        #expect(acted.role.userState == .dismissed && acted.counts.dismissed == 1)

        cloud.answer = #"{"deleted":4}"#
        #expect(try await sync.deleteRoles() == 4)
        #expect(cloud.sent[2].operation == "career-delete" && cloud.sent[2].body == .object([:]))
    }

    @Test func aRefusalSaysWhyAndAnAnswerThatIsNotUnderstoodIsSaidSo() async {
        let cloud = Cloud()
        cloud.status = 503
        do { _ = try await CareerSync(transport: cloud).roles(.new) } catch { #expect((error as? CloudError)?.message.contains("switched off") == true) }
        cloud.status = 200
        cloud.answer = #"{"roles":"many"}"#
        await #expect(throws: CloudError.self) { try await CareerSync(transport: cloud).roles(.new) }
    }

    @Test func theStatusCarriesTheCountsForTheBadgeWhenTheCloudSaysThem() throws {
        let s = try JSONDecoder().decode(CareerStatus.self, from: Data(#"{"ok":true,"enabled":true,"updatedAt":null,"lastRunAt":null,"watching":1,"sources":[],"counts":{"new":3,"open":5,"saved":1,"dismissed":2}}"#.utf8))
        #expect(s.counts?.new == 3)
        let old = try JSONDecoder().decode(CareerStatus.self, from: Data(#"{"ok":true,"enabled":true,"updatedAt":null,"lastRunAt":null,"watching":1,"sources":[]}"#.utf8))
        #expect(old.counts == nil)
    }
}
