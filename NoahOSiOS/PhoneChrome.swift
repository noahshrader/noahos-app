import SwiftUI
import UIKit

/// The system's own bars (the navigation bar's titles and buttons, the tab bar's labels and badges) in the theme's typefaces. Their text is the system's to draw, so it is set through the
/// bars' appearances: for the bars made after this, and for those that are already on the screen (set again when the theme or the text size changes).
@MainActor enum PhoneChrome {
    static func apply(_ typography: Typography) {
        let tab = tabBarAppearance(typography)
        let navigation = navigationBarAppearance(typography, background: .default), atScrollEdge = navigationBarAppearance(typography, background: .transparent)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
        UINavigationBar.appearance().standardAppearance = navigation
        UINavigationBar.appearance().compactAppearance = navigation
        UINavigationBar.appearance().scrollEdgeAppearance = atScrollEdge
        // the bars already shown are not remade by the proxies
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                restyle(window, navigationBar: { $0.standardAppearance = navigation; $0.compactAppearance = navigation; $0.scrollEdgeAppearance = atScrollEdge },
                        tabBar: { $0.standardAppearance = tab; $0.scrollEdgeAppearance = tab })
            }
        }
    }

    private static func restyle(_ view: UIView, navigationBar: (UINavigationBar) -> Void, tabBar: (UITabBar) -> Void) {
        if let bar = view as? UINavigationBar { navigationBar(bar) }
        if let bar = view as? UITabBar { tabBar(bar) }
        for subview in view.subviews { restyle(subview, navigationBar: navigationBar, tabBar: tabBar) }
    }

    /// The tabs' badges are the accent colour with white text, not the system's red; their labels are in the text typeface.
    private static func tabBarAppearance(_ typography: Typography) -> UITabBarAppearance {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        let label = typography.themedPlatformFont(.caption2, weight: .semibold)
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.badgeBackgroundColor = AccentTheme.solid
            layout.normal.badgeTextAttributes = [.foregroundColor: UIColor.white]
            if typography.theme.face(for: .body) != nil {
                layout.normal.titleTextAttributes = [.font: label]
                layout.selected.titleTextAttributes = [.font: label]
            }
        }
        return appearance
    }

    private enum Background { case `default`, transparent }

    /// Titles in the heading typeface (large ones as large as the system's), bar buttons in the text's; the background as the system's own bar has it (clear at the scroll edge).
    private static func navigationBarAppearance(_ typography: Typography, background: Background) -> UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        switch background {
        case .default: appearance.configureWithDefaultBackground()
        case .transparent: appearance.configureWithTransparentBackground()
        }
        if typography.theme.face(for: .heading) != nil {
            appearance.titleTextAttributes = [.font: typography.themedPlatformFont(.headline, voice: .heading, weight: .semibold)]
            appearance.largeTitleTextAttributes = [.font: typography.screenTitleFont]
        }
        if typography.theme.ink != nil {      // the titles are in the theme's ink too
            appearance.titleTextAttributes[.foregroundColor] = Palette.label
            appearance.largeTitleTextAttributes[.foregroundColor] = Palette.label
        }
        let button = buttonAppearance(typography)
        appearance.buttonAppearance = button
        appearance.doneButtonAppearance = button
        appearance.backButtonAppearance = button
        return appearance
    }

    private static func buttonAppearance(_ typography: Typography) -> UIBarButtonItemAppearance {
        let appearance = UIBarButtonItemAppearance()
        if typography.theme.face(for: .body) != nil {
            let attributes: [NSAttributedString.Key: Any] = [.font: typography.themedPlatformFont(.body)]
            for state in [appearance.normal, appearance.highlighted, appearance.disabled, appearance.focused] { state.titleTextAttributes = attributes }
        }
        return appearance
    }
}

extension View {
    /// A button of a bar (the navigation bar's), in the text's colour in every theme: the window's tint, the Noah Shrader theme's accent, is for what is chosen and what is actionable in a page, not for the icons of a bar.
    func barIcon() -> some View { tint(Color(Palette.label)) }
}
