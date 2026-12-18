import SwiftUI

/// A sort as the two choices it is made of: what it is ordered by, and which way it runs. Choosing another thing to order by gives the way
/// that usually runs (`NoteSort.ordered(by:)`); the list's menu and the default sort in Settings both offer them.
extension Binding where Value == NoteSort {
    var field: Binding<NoteSortField> { Binding<NoteSortField>(get: { wrappedValue.field }, set: { wrappedValue = wrappedValue.ordered(by: $0) }) }
    var direction: Binding<NoteSortDirection> { Binding<NoteSortDirection>(get: { wrappedValue.direction }, set: { wrappedValue = wrappedValue.running($0) }) }
}
