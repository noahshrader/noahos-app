import SwiftUI

extension View {
    /// How every sheet on the phone comes up: at three quarters of the screen, the one height, so it never goes up to full height (what
    /// does not fit scrolls and never lifts it), with its grab handle showing at the top centre, on a thick material rather than the
    /// system's more see-through glass. It has no close button: it is swiped down. The Mac's sheets have a size of their own.
    @ViewBuilder func threeQuarterSheet() -> some View {
        #if os(iOS)
        presentationDetents([.fraction(0.75)])
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .presentationBackground(.thickMaterial)
        #else
        self
        #endif
    }
}
