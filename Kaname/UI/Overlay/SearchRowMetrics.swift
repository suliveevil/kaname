import AppKit

/// How wide the palette's rows want to be.
///
/// Text measurement is AppKit's job, not the pure layer's, so it happens here and the
/// numbers go to `SearchPaletteWidth`, which decides what to do with them. The two together
/// keep the window and the rows from each computing a width the other does not know about:
/// the constants in `SearchPaletteWidth` are the ones this file measures against, and
/// `SearchResultRow` draws with those same constants.
///
/// Measured, not laid out: a real layout pass per row would cost a full `OverlayView`
/// render on every keystroke. The fonts are the row's own, so the numbers match what the
/// row draws.
@MainActor
enum SearchRowMetrics {
    /// The width the current results ask for, before `SearchPaletteWidth` clamps it.
    static func contentWidth(
        for items: [BindingItem],
        titleFor: (BindingItem) -> String,
        localization: Localization
    ) -> CGFloat {
        let restrictedText = localization.text(.panelRestrictedReason)
        let widths = items.map { item -> Double in
            let restriction = RestrictedActionPolicy.restriction(for: item)
            return SearchPaletteWidth.rowWidth(
                title: titleWidth(for: item, titleFor: titleFor),
                subgroup: textWidth(item.subgroup ?? "", size: TypeScale.caption),
                restricted: restriction.isRestricted ? textWidth(restrictedText, size: TypeScale.caption) : 0
            )
        }
        return CGFloat(SearchPaletteWidth.width(forRowWidths: widths))
    }

    /// The title plus the disabled marker beside it. The marker is drawn inside the same
    /// `HStack` as the title, so it costs the row its gap and a glyph.
    private static func titleWidth(for item: BindingItem, titleFor: (BindingItem) -> String) -> Double {
        let text = textWidth(titleFor(item), size: TypeScale.body)
        guard !item.isEnabled else { return text }
        return text + SearchPaletteWidth.titleGap / 3 + textWidth("−", size: TypeScale.micro)
    }

    private static func textWidth(_ text: String, size: CGFloat) -> Double {
        guard !text.isEmpty else { return 0 }
        let font = NSFont.systemFont(ofSize: size)
        return Double((text as NSString).size(withAttributes: [.font: font]).width)
    }
}
