import SwiftUI

extension CareerFeed {
    /// The phone's: whether Career Discovery is on is the workspace's settings (which either device sets and iCloud brings), and the cloud is reached with the pairing iCloud Keychain brings, as the
    /// cloud copy's is (`PhoneCloud`). The switch and the profile's main choices are on the phone's Settings page (`SystemSettings`), and the phone tells the cloud a change made there (`tell`), as the Mac does its own.
    static func forPhone(_ workspace: PhoneWorkspace, pairings: any CloudPairingStore = KeychainCloudPairingStore()) -> CareerFeed {
        CareerFeed(isEnabled: { workspace.state.career.enabled },
                   sync: { pairings.load()?.connection.map { CareerSync(transport: URLSessionCloudTransport(server: $0.server, token: $0.token)) } })
    }
}

/// The row of the Feed's Career section: Career Discovery's name, when it last ran, and a badge of what is new.
struct CareerFeedRow: View {
    @Environment(\.typography) private var typography
    let feed: CareerFeed

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(Feed.careerTitle).themedFont(.headline).lineLimit(1)
                Text(CareerSummary.lastRan(feed.status)).rowDetailStyle(typography).lineLimit(1)
            }
            Spacer(minLength: 8)
            CountBadge(count: feed.newCount)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Feed.careerTitle), \(feed.newCount) new")
    }
}
