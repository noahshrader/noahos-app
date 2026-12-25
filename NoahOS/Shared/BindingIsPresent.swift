import SwiftUI

extension Binding where Value == Bool {
    /// Whether `value` is set, for what is shown while it is (an alert, a sheet): dismissing it clears the value.
    static func isPresent<Wrapped>(_ value: Binding<Wrapped?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
