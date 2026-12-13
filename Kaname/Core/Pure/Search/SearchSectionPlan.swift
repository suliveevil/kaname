import Foundation

/// The runs of results that become one card each, outside the view.
///
/// The palette draws a card per `displayGroup`, and the window has to be sized for the same
/// cards before anything is drawn. Both sides call this, so "how many sections" cannot mean
/// one thing to the layout and another to the drawing.
nonisolated enum SearchSectionPlan {
    struct Group: Equatable {
        let title: String
        let indices: [Int]
    }

    /// Groups in first-seen order, keeping each section's results in result order.
    static func groups(of items: [BindingItem]) -> [Group] {
        var order: [String] = []
        var rows: [String: [Int]] = [:]
        for (index, item) in items.enumerated() {
            let key = item.displayGroup
            if rows[key] == nil { order.append(key) }
            rows[key, default: []].append(index)
        }
        return order.map { Group(title: $0, indices: rows[$0] ?? []) }
    }
}