import SwiftUI

/// How a host sets the sections of Goals and of the Feed (each a heading over what it says) where it sets them its own way: the phone's, a
/// heading that rolls up over an outlined card. Without one (the Mac's) a page sets its sections itself, as headings in a flow.
struct PageSectionStyle {
    /// The room between a section's edge and what it holds, which what stands under the sections lines up with.
    let inset: CGFloat
    /// A section: its `title` (as a host reads it out), what stands `accessory` to it on the heading's line, and its `content`.
    let section: (_ title: String, _ accessory: AnyView, _ content: AnyView) -> AnyView
}

extension EnvironmentValues {
    @Entry var pageSectionStyle: PageSectionStyle?
}
