#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devFeed` (with `-devWorkspace` on a disposable workspace whose `Resources` folder holds `Design/Design Summary.md`, `Brand/Brand Summary.md` and
    /// `The Value of Inconvenient Design.md`) checks the Feed's tabs follow the summary notes on disk, and that a
    /// link in a summary opens its note. Launch with `-rightSidebarVisible YES -rightSidebarTab feed -devHold` to look at it.
    func runFeedScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL else { s.check("a workspace is open", false); s.finish() }
            let folder = root.appending(path: state.feed.folder)
            func reread() async { await refreshIndex(); try? await Task.sleep(for: .milliseconds(200)) }

            await reread()
            let names = feedTopics.map(\.name)
            s.check("a tab for each folder's summary, by name (\(names))", names == ["Brand", "Design"])

            let added = folder.appending(path: "Aardvark/Aardvark Summary.md")
            try? FileManager.default.createDirectory(at: added.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "#### Themes\n- One\n".write(to: added, atomically: true, encoding: .utf8)
            await reread()
            s.check("a new summary is a new tab", feedTopics.map(\.name).prefix(2) == ["Aardvark", "Brand"])
            try? FileManager.default.removeItem(at: added.deletingLastPathComponent())
            await reread()
            s.check("and a deleted one is gone", !feedTopics.map(\.name).contains("Aardvark"))

            followLink(target: "The Value of Inconvenient Design", heading: nil, fromFolder: state.feed.folder)
            try? await Task.sleep(for: .milliseconds(300))
            s.check("a link in a summary opens its note (\(noteSelection ?? "nil"))", noteSelection == "Resources/The Value of Inconvenient Design.md")

            if CommandLine.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(40)) }
            s.finish()
        }
    }
}
#endif
