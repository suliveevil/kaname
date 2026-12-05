import Foundation

/// How much of the panel title bar fits at a given width.
///
/// The panel can be as narrow as 300 pt (one column, beside the window) and as wide as the
/// screen. The chrome gives way in a fixed order — the result count first, then the
/// favourites toggle, the subtitle and the app name, and finally the search field shrinks —
/// while the settings and close buttons never leave. The thresholds are pure arithmetic, so
/// they live here instead of inside the view and can be tested.
nonisolated enum HeaderLayout {
    /// How many characters the palette's query field can show at its widest.
    ///
    /// A query is read as a phrase — "screenshot full screen", "move to end of document" —
    /// and a field that shows half of it makes the user type blind for the rest. Sixty
    /// characters is the length of the longest command names this app lists plus the words
    /// around them.
    ///
    /// This is a ceiling, not a floor. The palette is sized by its results
    /// (`SearchPaletteWidth`), and the field takes whatever the title bar has left; sixty
    /// characters is how much it gets when the results are wide enough to need the room.
    /// Pinning the palette to sixty characters regardless of content is what left a
    /// 1000 pt window holding three-character titles.
    static let searchCharacters: Double = 60
    /// How many characters the field keeps when the results are as narrow as they get.
    ///
    /// Twenty characters is a phrase, not a word: the field at its narrowest still shows
    /// "move to end of doc" rather than cutting it at "move to".
    static let searchMinimumCharacters: Double = 20
    /// One character's advance in the field's font (`.body`, 13 pt). Measured on 60-character
    /// samples of real command names and sentences: 6.2–6.9 pt. Seven leaves headroom for
    /// wider glyphs without pricing the palette for a string of capitals.
    static let searchCharacterAdvance: Double = 7
    /// Everything in the field that is not text: 16 pt of horizontal padding, a 14 pt
    /// magnifying glass, the 8 pt gap after it, and the 26 pt clear control that appears as
    /// soon as there is something to clear.
    static let searchFieldChrome: Double = 64
    /// The field has to be this wide to hold `searchCharacters` characters.
    static var searchFieldWidth: Double {
        searchCharacters * searchCharacterAdvance + searchFieldChrome
    }
    /// The field has to be this wide to hold `searchMinimumCharacters` characters.
    static var searchFieldMinimumWidth: Double {
        searchMinimumCharacters * searchCharacterAdvance + searchFieldChrome
    }
    /// The field never shrinks below this, however narrow the screen: enough to type a word
    /// and see it. Only reachable when the palette has been clamped to a screen too small
    /// for `searchMinimumWidth`.
    static let searchFieldFloor: Double = 110
    /// Everything in the title bar that is not the field: the horizontal padding, the back
    /// control and the app's identity, the two springs, the scope menu and the action
    /// buttons. Measured at 516 pt with a short app name and the English strings; the
    /// identity truncates rather than push the field out, so a long name costs the name
    /// and not the query.
    static let searchHeaderChrome: Double = 516
    /// The narrowest palette that still gives the field its twenty characters.
    static var searchMinimumWidth: Double { searchFieldMinimumWidth + searchHeaderChrome }
    /// The widest palette, where the field gets its sixty characters.
    static var searchMaximumWidth: Double { searchFieldWidth + searchHeaderChrome }

    /// The field's width inside a palette of `width`.
    ///
    /// One formula, no tiers: the field takes everything the title bar has left, clamped
    /// between twenty and sixty characters. The palette's own width is decided by its
    /// results (`SearchPaletteWidth`), so this is the other half of that decision — the
    /// window can be any width and the field still fills it.
    static func searchFieldWidth(forPaletteWidth width: Double) -> Double {
        min(max(width - searchHeaderChrome, searchFieldFloor), searchFieldWidth)
    }

    case full
    case tight
    case minimal

    init(width: Double) {
        if width >= 600 {
            self = .full
        } else if width >= 460 {
            self = .tight
        } else {
            self = .minimal
        }
    }

    /// Only the widest layout has room for the result count.
    var showsCount: Bool { self == .full }
    /// The favourites shortcut is the first control to go: rows carry the star as well.
    var showsFavoritesToggle: Bool { self != .minimal }
    /// The four modifier chips cost about 89 pt (4 × 20 plus three 3 pt gaps). They leave
    /// with the subtitle and the app
    /// name — below 460 pt the panel is a single column and needs the width for rows.
    var showsModifierFilter: Bool { self != .minimal }
    var showsAppName: Bool { self != .minimal }
    var showsSubtitle: Bool { self != .minimal }
}
