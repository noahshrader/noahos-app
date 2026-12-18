#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// How a note's properties look at the top of it: a rounded box like a code block's, with the properties' names in one column and
/// their values in the other, in the small size. Made by `LivePreviewStyler` for the frontmatter's lines and drawn by
/// `PreviewFragment` in the room those lines leave; the YAML stays the text underneath, and is changed by `PropertyEditing`.
final class PropertiesLook {
    /// How far the box reaches past the text on each side, as a code block's does.
    static let overhang: CGFloat = 4
    /// The room between the box and the text under it.
    static let gap: CGFloat = 16

    /// As drawn, in points.
    let size: CGSize
    private let radius: CGFloat
    private let padding: CGSize
    private let rows: [(name: CellText, value: CellText?, height: CGFloat)]
    private let valueWidth: CGFloat
    private let valueX: CGFloat
    private let rowGap: CGFloat

    /// The properties laid out in a column of text `width` wide. The value of the property being edited (`editing`) is not drawn: the
    /// text view over it shows it.
    init(_ properties: [NoteProperty], width: CGFloat, typography: Typography, editing: Int? = nil) {
        let font = typography.platformFont(.property)
        padding = CGSize(width: typography.propertiesPaddingX, height: typography.propertiesPaddingY)
        radius = typography.codeBlockRadius
        rowGap = typography.propertiesRowGap
        let inner = width + 2 * Self.overhang - 2 * padding.width
        let names = properties.map { NSAttributedString(string: $0.name, attributes: [.font: font, .foregroundColor: Palette.secondaryLabel]) }
        // the names take what they need, up to a third of the box, and the values the rest
        let nameWidth = min((names.map { $0.size().width }.max() ?? 0).rounded(.up), (inner / 3).rounded())
        valueX = padding.width + nameWidth + typography.propertiesColumnGap
        valueWidth = max(inner - nameWidth - typography.propertiesColumnGap, 1)
        let valueWidth = valueWidth
        rows = zip(properties, names).enumerated().map { index, pair in
            let (property, name) = pair
            let nameText = CellText(name, width: nameWidth), value = CellText(Self.text(of: property.value, font: font), width: valueWidth)
            return (nameText, index == editing ? nil : value, max(nameText.height, value.height, typography.lineHeight(.property)))
        }
        let gaps = CGFloat(max(rows.count - 1, 0)) * rowGap
        size = CGSize(width: width + 2 * Self.overhang, height: rows.map(\.height).reduce(0, +) + gaps + 2 * padding.height)
    }

    /// A value as the text it shows: a date as a date, anything else as the text that is edited (tags in the accent colour, as they are
    /// in a note).
    private static func text(of value: NoteProperty.Value, font: PlatformFont) -> NSAttributedString {
        var color = Palette.label
        if case .tags = value { color = Palette.accent }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        guard case .date(let date, let hasTime) = value else { return NSAttributedString(string: value.editableText ?? "", attributes: attributes) }
        let style = Date.FormatStyle().month(.abbreviated).day().year()
        return NSAttributedString(string: hasTime ? date.formatted(style.hour().minute()) : date.formatted(style), attributes: attributes)
    }

    // MARK: Where things are, relative to the box's top left

    var rowCount: Int { rows.count }

    /// The row at `point`: the band it and half the gaps beside it take, across the box (the room round the rows goes to the first
    /// and the last).
    func row(at point: CGPoint) -> Int? {
        guard point.x >= 0, point.x < size.width, point.y >= 0, point.y < size.height else { return nil }
        var top = padding.height
        for (index, row) in rows.enumerated() {
            let bottom = top + row.height
            if index == rows.count - 1 || point.y < bottom + rowGap / 2 { return index }
            top = bottom + rowGap
        }
        return nil
    }

    /// Whether `point` is in the column of the names, which is also the room beside it up to the values.
    func isInNames(_ point: CGPoint) -> Bool { point.x < valueX }

    /// Where a row's value is: where a text view over it goes.
    func valueRect(ofRow index: Int) -> CGRect {
        let top = padding.height + rows[..<index].reduce(0) { $0 + $1.height + rowGap }
        return CGRect(x: valueX, y: top, width: valueWidth, height: rows[index].height)
    }

    /// Draws the box with its top left at `origin`, in a flipped graphics context.
    func draw(at origin: CGPoint) {
        Palette.label.withAlphaComponent(0.05).setFill()
        PlatformPath.rounded(CGRect(origin: origin, size: size), radius: radius).fill()
        var y = origin.y + padding.height
        for row in rows {
            row.name.draw(at: CGPoint(x: origin.x + padding.width, y: y))
            row.value?.draw(at: CGPoint(x: origin.x + valueX, y: y))
            y += row.height + rowGap
        }
    }
}
