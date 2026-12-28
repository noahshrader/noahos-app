import SwiftUI
import UIKit

/// The More tab: not a screen of its own, but the native popover of what it holds (`MoreMenu`), opened from its icon in the tab bar, and the screen chosen there (`MoreScreen`).
/// `PhoneTabs` opens and closes the menu; this is what the menu and the tab show, and what they read of the system's tab bar (`TabBarChrome`).

/// The choices in More's popover, one row each with its icon, the inbox's with the number of notes in it as a badge.
struct MoreMenu: View {
    let items: [PhoneNavigation.MoreItem]
    /// The notes in the inbox.
    let inboxCount: Int
    let choose: (PhoneNavigation.MoreItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button { choose(item) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.symbol).frame(width: 28)      // the titles line up whatever the icon's width
                        Text(item.title)
                        Spacer(minLength: 16)
                        if item == .inbox, inboxCount > 0 { CountBadge(count: inboxCount) }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if item != items.last { Divider().padding(.leading, 16) }
            }
        }
        .frame(minWidth: 220)
        .padding(.vertical, 4)
        .background(TabBarPassthrough())
    }
}

/// A number in the accent colour with white text, as the tab bar draws its badges (`PhoneTabs.styleBadges`).
private struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(count.formatted())
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(minWidth: 22, minHeight: 22)
            .background(Color(Palette.accent), in: Capsule())
    }
}

/// What the More tab shows: the screen chosen in its menu, each with a navigation stack of its own; while the menu is open from another tab, that tab's screen as it was
/// (`PhoneNavigation.backdrop`), since the tab bar lights More and so shows this tab.
struct MoreScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation

    var body: some View {
        switch navigation.place == .more ? navigation.moreItem : nil {
        case nil:
            Color(.systemBackground)
                .overlay(alignment: .top) { if let backdrop = navigation.backdrop { Image(uiImage: backdrop) } }
                .ignoresSafeArea()
        case .inbox?: InboxScreen()
        case .scratchpad?: ScratchpadScreen()
        case .feed?:
            NavigationStack { if vault.vaultURL == nil { NeedsVault() } else { FeedScreen() } }
        case .timeline?:
            NavigationStack {
                if vault.vaultURL == nil { NeedsVault() } else {
                    TimelineScreen { id in
                        vault.open(noteID: id)      // in the Planner, as a search's result is
                        navigation.show(id, in: vault)
                    }
                }
            }
        }
    }
}

/// What More's menu reads of the system's tab bar, which SwiftUI's `TabView` does not give: where More's icon is (for the popover to point at), a picture of the screen
/// above the bar, and the bar itself (for its touches to pass the popover). The bar is found in the window, and a tab in it by its title.
@MainActor enum TabBarChrome {
    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
    }

    static func tabBar(in view: UIView) -> UITabBar? {
        if let bar = view as? UITabBar { return bar }
        return view.subviews.lazy.compactMap(tabBar(in:)).first
    }

    /// The frame, in the window, of the tab titled `title`: the control that holds the label with that title (the first such: the bar draws its tabs twice, lit and not, in
    /// one place); the bar's last share of its width if there is none (the bar's own drawing changed).
    static func frame(ofTab title: String) -> CGRect? {
        guard let window, let bar = tabBar(in: window) else { return nil }
        func label(in view: UIView) -> UILabel? {
            if let label = view as? UILabel, label.text == title { return label }
            return view.subviews.lazy.compactMap(label(in:)).first
        }
        var tab: UIView? = label(in: bar)
        while let view = tab, !(view is UIControl) { tab = view.superview }
        if let tab, tab !== bar { return tab.convert(tab.bounds, to: window) }
        let share = bar.bounds.width / CGFloat(max(bar.items?.count ?? 1, 1))
        return bar.convert(CGRect(x: bar.bounds.maxX - share, y: 0, width: share, height: bar.bounds.height), to: window)
    }

    /// The window as it is on the screen, the tab bar's side of it (from the bar to the screen's edge) left as the background, for a screen to be shown behind a menu as it was.
    static func backdrop() -> UIImage? {
        guard let window else { return nil }
        let bounds = window.bounds
        let bar = tabBar(in: window).map { $0.convert($0.bounds, to: window) }
        return UIGraphicsImageRenderer(bounds: bounds).image { context in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
            guard let bar else { return }
            UIColor.systemBackground.setFill()
            context.fill(bar.midY > bounds.midY ? CGRect(x: 0, y: bar.minY, width: bounds.width, height: bounds.maxY - bar.minY)      // a bar at the bottom (a phone)
                                                 : CGRect(x: 0, y: 0, width: bounds.width, height: bar.maxY))                             // or at the top (an iPad)
        }
    }
}

/// Lets a touch on the tab bar reach it while the popover is up, which the popover would otherwise take to close itself (and not pass on): a tap on a tab goes to the tab at
/// once, and the tab bar's choice closes the menu (`PhoneTabs.shownPlace`), so the lit tab follows the finger and does not wait for the menu to be gone.
private struct TabBarPassthrough: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            var presented: UIViewController? = self      // the popover's own controller, which holds this one
            while let current = presented, current.popoverPresentationController == nil { presented = current.parent }
            guard let popover = presented?.popoverPresentationController, let window = popover.presentingViewController.view.window,
                  let bar = TabBarChrome.tabBar(in: window) else { return }
            popover.passthroughViews = [bar]
        }
    }
}
