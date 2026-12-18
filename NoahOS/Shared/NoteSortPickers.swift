import SwiftUI

/// The two choices of how a list of notes is sorted, for a menu: by what (date modified, date created, title), and in which order. The
/// same on the Mac's list header and the phone's list bar.
struct NoteSortPickers: View {
    @Binding var sort: NoteSort

    var body: some View {
        Picker("Sort By", selection: $sort.field) {
            ForEach(NoteSortField.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.inline)
        Divider()
        Picker("Order", selection: $sort.direction) {
            ForEach(NoteSortDirection.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}
