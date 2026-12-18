#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devFeed` (with `-devVault` on a disposable vault whose `Resources` folder holds `Overview Summary.md`,
    /// `Design Summary.md` and `The Value of Inconvenient Design.md`) checks the Feed's tabs follow the summary notes on disk, and that a
    /// link in a summary opens its note. Launch with `-rightSidebarVisible YES -rightSidebarTab feed -devHold` to look at it.
    func runFeedScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = vaultURL else { s.check("a vault is open", false); s.finish() }
            let folder = root.appending(path: state.feed.folder)
            func reread() async { await refreshIndex(); try? await Task.sleep(for: .milliseconds(200)) }

            await reread()
            let names = feedTopics.map(\.name)
            s.check("a tab for each summary, the overview first (\(names.prefix(3)))", names.first == "Overview" && names.contains("Design") && !names.contains("The Value of Inconvenient Design"))

            let added = folder.appending(path: "Aardvark Summary.md")
            try? "#### Themes\n- One\n".write(to: added, atomically: true, encoding: .utf8)
            await reread()
            s.check("a new summary is a new tab", feedTopics.map(\.name).prefix(2) == ["Overview", "Aardvark"])
            try? FileManager.default.removeItem(at: added)
            await reread()
            s.check("and a deleted one is gone", !feedTopics.map(\.name).contains("Aardvark"))

            follow(target: "The Value of Inconvenient Design", heading: nil, fromFolder: state.feed.folder, noteID: "Resources/Overview Summary.md")
            try? await Task.sleep(for: .milliseconds(300))
            s.check("a link in a summary opens its note (\(noteSelection ?? "nil"))", noteSelection == "Resources/The Value of Inconvenient Design.md")

            if CommandLine.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(40)) }
            s.finish()
        }
    }
}
#endif
