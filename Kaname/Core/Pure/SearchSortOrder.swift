import Foundation

/// Which order the search palette lists its results in.
///
/// The palette ranks by relevance: a query that matches a command name beats one that only
/// matches a menu path, and that is what makes typing a phrase useful. The two panel orders
/// exist as overrides for a person who wants the palette to read like a reference card
/// instead — "show me everything ⌘ owns" — and they reuse `PanelSortOrder`'s ordering rules
/// so the two surfaces cannot disagree about what "by modifier" means.
///
/// `byRelevance` is the default and the behaviour every earlier build had, so an existing
/// settings file adopts it without a migration step.
nonisolated enum SearchSortOrder: String, Codable, CaseIterable, Hashable, Sendable {
    /// Best match first. The palette's own ranking, unchanged.
    case byRelevance
    /// The reference-card order: by the shortcut itself, ⌘ first.
    case byModifier
    /// Menu-bar order: every top-level menu stays together, in menu-bar order.
    case byMenuGroup

    var titleKey: L10nKey {
        switch self {
        case .byRelevance: return .searchOrderByRelevance
        case .byModifier: return .panelOrderByModifier
        case .byMenuGroup: return .panelOrderByMenuGroup
        }
    }

    /// The panel ordering this choice delegates to, or `nil` when the palette keeps its own
    /// ranking. One place decides, so a view never re-derives "is this an override".
    var panelOrder: PanelSortOrder? {
        switch self {
        case .byRelevance: return nil
        case .byModifier: return .byModifier
        case .byMenuGroup: return .byMenuGroup
        }
    }

    /// An unknown value must not fail the whole settings file — see `SearchPlacement`'s
    /// decoder for why. `byRelevance` is the fallback: it is what the palette did before the
    /// split, so a file this build cannot read keeps the behaviour it had.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SearchSortOrder(rawValue: raw) ?? .byRelevance
    }
}
