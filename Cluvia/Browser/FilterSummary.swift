import Foundation

/// Wording for a filtered resource table: the subtitle count and the empty state. Keeps "nothing matches the filter"
/// apart from "nothing exists in this scope", which call for different fixes (clear the filter vs change the scope).
struct FilterSummary: Equatable {
    let kindTitle: String
    /// Rows in the watched scope before filtering, and after.
    let total: Int
    let visible: Int
    let query: String
    /// Selected namespaces; empty means all namespaces. Ignored for cluster-scoped kinds.
    let namespaces: [String]
    let namespaced: Bool

    var isFiltering: Bool { !RowFilter(query).isEmpty }

    /// "Pods · 3 of 12 · prod": kind, count and scope. The subtitle stays visible when a narrow window moves the
    /// namespace menu into the toolbar's overflow, so the scope is readable before acting on a row.
    var subtitle: String {
        let count = isFiltering ? "\(visible) of \(total)" : "\(total)"
        return "\(kindTitle) · \(count) · \(Self.compactScope(namespaces, namespaced: namespaced))"
    }

    /// Short scope: "cluster-wide", "all namespaces", one or two names, or "5 namespaces".
    static func compactScope(_ namespaces: [String], namespaced: Bool) -> String {
        guard namespaced else { return "cluster-wide" }
        switch namespaces.count {
        case 0: return "all namespaces"
        case 1, 2: return namespaces.joined(separator: ", ")
        default: return "\(namespaces.count) namespaces"
        }
    }

    /// Where the rows come from, as a phrase: "all namespaces", "namespace prod", "namespaces a, b", "the cluster".
    var scope: String {
        guard namespaced else { return "the cluster" }
        switch namespaces.count {
        case 0: return "all namespaces"
        case 1: return "namespace \(namespaces[0])"
        default: return "namespaces \(namespaces.joined(separator: ", "))"
        }
    }

    enum Empty: Equatable {
        /// The scope holds no objects of this kind; the filter is not the reason.
        case emptyScope(title: String, description: String)
        /// Objects exist but the filter hides all of them.
        case noMatches(title: String, description: String)
    }

    /// The empty state to show, or nil when rows are visible.
    var empty: Empty? {
        guard visible == 0 else { return nil }
        if total == 0 {
            return .emptyScope(title: "No \(kindTitle)", description: "There are no \(kindTitle) in \(scope).")
        }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return .noMatches(
            title: "No Matches",
            description: "None of the \(total) \(kindTitle) in \(scope) match “\(trimmed)”."
        )
    }
}
