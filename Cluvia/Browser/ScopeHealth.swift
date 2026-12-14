import KubeKit

/// How current each watched scope (a namespace, or the whole cluster) is. When several namespaces are watched, one
/// can fail or fall behind while the others stay live; the table then has to say which rows can be trusted.
struct ScopeHealth: Equatable {
    enum State: Equatable {
        case current
        case loading
        /// The watch dropped; the rows shown are the last known state.
        case stale(reason: String)
        /// The server refuses this scope (forbidden, not found); no rows from it.
        case unavailable(reason: String)

        init(_ phase: ReflectorPhase) {
            switch phase {
            case .live: self = .current
            case .connecting: self = .loading
            case let .reconnecting(reason): self = .stale(reason: reason)
            case let .failed(reason): self = .unavailable(reason: reason)
            }
        }
    }

    struct Scope: Equatable {
        /// nil for all namespaces or a cluster-scoped kind.
        let namespace: String?
        let state: State
    }

    let scopes: [Scope]

    init(scopes: [Scope]) {
        self.scopes = scopes
    }

    init(_ phases: [(namespace: String?, phase: ReflectorPhase)]) {
        scopes = phases.map { Scope(namespace: $0.namespace, state: State($0.phase)) }
    }

    /// Namespaces whose rows are last known state, marked in the table's Namespace column.
    var staleNamespaces: Set<String> {
        Set(scopes.compactMap { scope in
            if case .stale = scope.state { scope.namespace } else { nil }
        })
    }

    /// One line per scope that is not current, in words so the state never depends on color. Empty when all are
    /// current or still loading.
    var notices: [Notice] {
        let several = scopes.count > 1
        return scopes.compactMap { scope in
            let name = scope.namespace.map { "Namespace \($0)" } ?? "Cluster"
            switch scope.state {
            case .current, .loading:
                return nil
            case let .stale(reason):
                let subject = several ? "\(name): showing" : "Showing"
                return Notice(kind: .stale, text: "\(subject) last known state while reconnecting. \(reason)")
            case let .unavailable(reason):
                let subject = several ? "\(name): unavailable" : "Unavailable"
                return Notice(kind: .unavailable, text: "\(subject), no rows listed. \(reason)")
            }
        }
    }

    struct Notice: Equatable, Hashable {
        enum Kind { case stale, unavailable }
        let kind: Kind
        let text: String
    }

    /// Text for a row's Namespace cell: the namespace, with "(stale)" when its scope is reconnecting.
    static func namespaceLabel(_ namespace: String?, stale: Set<String>) -> String {
        guard let namespace else { return "" }
        return stale.contains(namespace) ? "\(namespace) (stale)" : namespace
    }
}
