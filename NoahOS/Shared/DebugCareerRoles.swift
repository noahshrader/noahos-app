#if DEBUG
import Foundation

/// Invented roles for Career Discovery's page, so that it can be looked at and driven without a cloud.
enum DebugCareerRoles {
    static let sample: [CareerRole] = [
        CareerRole(id: "1", company: "Linear", title: "Senior / Staff Product Designer", url: "https://example.com/1", location: "North America", eligibility: .eligible, salaryText: "$220,000 - $268,250",
                   firstSeenAt: "2027-01-01T06:41:00Z", priority: .high, fitSummary: "A staff product design role on a B2B product for engineering teams, with ownership of whole areas and close work with engineers.", caveats: "Levels are combined, so the scope may be senior rather than staff."),
        CareerRole(id: "2", company: "Ramp", title: "Principal Product Designer, Design Systems Lead", url: "https://example.com/2", location: "New York, NY (HQ); San Francisco, CA; Remote (US)", eligibility: .eligible, salaryText: "$280K - $385K",
                   firstSeenAt: "2027-01-01T06:41:00Z", priority: .high, fitSummary: "Principal-level, leads a design system on a data-dense finance product, and remote in the US is offered.", caveats: ""),
        CareerRole(id: "3", company: "Wintermeyer Ventures", title: "Founding Designer", url: "https://example.com/3", location: "United States", eligibility: .eligible, salaryText: "150000 - 180000 USD annual",
                   firstSeenAt: "2026-12-31T06:41:00Z", priority: .medium, fitSummary: "The first design hire at an early-stage fintech, shaping the product and visual identity.", caveats: "Hired through a recruiter and the company is not named."),
        CareerRole(id: "4", company: "Acme", title: "Design Manager", url: "https://example.com/4", location: "Worldwide", eligibility: .unclear, firstSeenAt: "2026-12-30T06:41:00Z", priority: .low),
        CareerRole(id: "5", company: "Northwind", title: "Director of Product Design", url: "https://example.com/5", location: "Remote", eligibility: .eligible, firstSeenAt: "2026-12-20T06:41:00Z", priority: .high,
                   fitSummary: "A director role over product design at a SaaS company.", listed: false, seen: true, userState: .saved),
        CareerRole(id: "6", company: "Contoso", title: "UX Designer", url: "https://example.com/6", location: "Remote - US", eligibility: .eligible, firstSeenAt: "2026-12-28T06:41:00Z", priority: .low, seen: true),
        CareerRole(id: "7", company: "Globex", title: "Product Designer", url: "https://example.com/7", location: "Remote - US", eligibility: .eligible, firstSeenAt: "2026-12-27T06:41:00Z", priority: .medium, seen: true, userState: .dismissed),
    ]

    static let status = CareerStatus(
        ok: true, enabled: true, updatedAt: nil, lastRunAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3 * 3600)), watching: 2, roles: 5, sources: [
            CareerSourceStatus(kind: "jobicy", address: "https://jobicy.com", name: "Jobicy", checkedAt: nil, ok: false, error: "The site answered 503.", listings: 0)],
        model: CareerModelStatus(configured: true, name: "gpt-5.4-nano", calls: 12, costUsd: 0.03, limitReached: false), counts: nil)
}
#endif
