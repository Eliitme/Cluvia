import KubeKit
import SwiftUI

/// Live table for one resource kind, with filter, namespace scope and the detail inspector.
struct ResourceBrowserView: View {
    @Bindable var session: ClusterSession
    let kind: ResourceKind
    /// One store per watched scope (all namespaces, or each selected namespace).
    @State private var stores: [ResourceStore<ResourceTableRow>] = []
    /// The scope of each store, in the same order.
    @State private var storeScopes: [String?] = []
    @State private var filter = Self.initialFilter
    @State private var usage = LiveUsageModel()

    /// Debug-only `-CluviaFilter <query>` pre-fills the filter for automated UI checks.
    private static var initialFilter: String {
        #if DEBUG
        UserDefaults.standard.string(forKey: "CluviaFilter") ?? ""
        #else
        ""
        #endif
    }

    private var showsUsage: Bool { session.metricsAvailable && LiveUsageModel.supports(kind) }

    private var scopes: [String?] {
        kind.namespaced ? session.watchNamespaces : [nil]
    }

    /// The namespace column is redundant only when exactly one namespace is shown.
    private var showNamespace: Bool {
        kind.namespaced && !(scopes.count == 1 && scopes[0] != nil)
    }

    private var columns: [ResourceTableColumn] {
        stores.first { !$0.columns.isEmpty }?.columns ?? []
    }

    /// The least healthy phase across scopes, which is what the user needs to know about.
    private var phase: ReflectorPhase? {
        let phases = stores.map(\.phase)
        return phases.first { if case .failed = $0 { true } else { false } }
            ?? phases.first { if case .reconnecting = $0 { true } else { false } }
            ?? phases.first { $0 == .connecting }
            ?? phases.first
    }

    /// Per-scope state, so one failing or reconnecting namespace is named rather than folded into the others.
    private var health: ScopeHealth {
        ScopeHealth(zip(storeScopes, stores).map { (namespace: $0, phase: $1.phase) })
    }

    private var allRows: [ResourceTableRow] {
        stores.count == 1 ? stores[0].items : stores.flatMap(\.items)
    }

    private func visibleRows(of all: [ResourceTableRow]) -> [ResourceTableRow] {
        let query = RowFilter(filter)
        guard !query.isEmpty else { return all }
        let columns = columns
        return all.filter { query.matches($0, columns: columns) }
    }

    private func summary(total: Int, visible: Int) -> FilterSummary {
        FilterSummary(kindTitle: kind.title, total: total, visible: visible, query: filter,
                      namespaces: session.selectedNamespaces.sorted(), namespaced: kind.namespaced)
    }

    var body: some View {
        let all = allRows
        let rows = visibleRows(of: all)
        let summary = summary(total: all.count, visible: rows.count)
        split(rows, summary: summary)
            .searchable(text: $filter, placement: .toolbar, prompt: "Filter (name, label, status:running)")
            .searchSuggestions {
                // Shown while the field is empty; Escape clears a filter and restores every row in the scope.
                if filter.isEmpty {
                    ForEach(FilterExamples.examples(columns: columns, rows: all, showNamespace: showNamespace), id: \.self) { example in
                        Text("\(example.query) — \(example.explanation)").searchCompletion(example.query)
                    }
                }
            }
            .toolbar {
                ToolbarItem {
                    Button { session.createResource(of: kind) } label: { Label("New \(kind.kind)", systemImage: "plus") }
                        .help("New \(kind.kind) from template")
                }
                ToolbarItem { if kind.namespaced { NamespacePicker(session: session) } }
                ToolbarItem { SavedViewsMenu(session: session, kind: kind, filter: filter) }
                ToolbarItem {
                    Button { session.showInspector.toggle() } label: { Label("Details", systemImage: "sidebar.right") }
                        .disabled(session.selectedObject == nil)
                        .keyboardShortcut("i", modifiers: [.command, .option])
                }
            }
            .navigationSubtitle(summary.subtitle)
            .onChange(of: session.requestedFilter, initial: true) { _, requested in
                guard let requested else { return }
                filter = requested
                session.requestedFilter = nil
            }
            .onChange(of: session.selectedObject.map { key in rows.contains { $0.id == key } } ?? false, initial: true) {
                session.selectionVisible = $1
            }
            .onDisappear { session.selectionVisible = false }
            .onChange(of: stores.reduce(0) { $0 + $1.items.count }) { _, total in
                guard stores.allSatisfy({ $0.phase == .live }) else { return }
                session.updateCount(kind.gvr, total)
            }
            .onChange(of: session.selectedObject, initial: true) { _, selected in
                if selected != nil { session.showInspector = true }
            }
            .task(id: scopes) {
                guard showsUsage, let client = session.client else { return }
                await usage.poll(client: client, kind: kind, scopes: scopes)
            }
            .task(id: scopes) {
                guard let registry = session.registry else { return }
                let scopes = scopes
                stores = scopes.map { registry.acquire(kind.gvr, namespace: $0) }
                storeScopes = scopes
                defer { scopes.forEach { registry.release(kind.gvr, namespace: $0) } }
                // Holds the watches until the view goes away or the scopes change.
                try? await Task.sleep(for: .seconds(1_000_000_000))
            }
    }

    /// The table and, for a selected object, its detail panel.
    private func split(_ rows: [ResourceTableRow], summary: FilterSummary) -> some View {
        let row = session.selectedObject.flatMap { key in rows.first { $0.id == key } }
        return DetailPanelSplit(showsPanel: session.showInspector && row != nil) {
            let health = health
            table(rows, staleNamespaces: health.staleNamespaces)
                .overlay { overlay(summary) }
                .safeAreaInset(edge: .bottom, spacing: 0) { phaseBanner(health) }
        } panel: {
            if let row {
                ResourceDetailView(session: session, kind: kind, row: row)
                    .id(row.id) // fresh model per object: never show the previous object's data or hide its error
            }
        }
    }

    private func table(_ rows: [ResourceTableRow], staleNamespaces: Set<String>) -> ResourceTableView {
        let extras = showsUsage ? usage.extras(for: kind) : TableExtras.none
        return ResourceTableView(
            columns: columns, rows: rows, showNamespace: showNamespace, selection: $session.selectedObject,
            actions: ResourceAction.available(for: kind), onAction: { action, row in
                session.request(action, kind: kind, key: row.id)
            }, blockedReason: { session.blockedReason($0, kind: kind, key: $1.id) }, prepareActions: { row in
                Task { await session.preparePermissions(kind: kind, key: row.id) }
            }, extras: extras, staleNamespaces: staleNamespaces
        )
    }

    @ViewBuilder
    private func overlay(_ summary: FilterSummary) -> some View {
        if let empty = summary.empty, let phase {
            switch (phase, empty) {
            case (.connecting, _):
                ProgressView()
            case let (.failed(reason), _):
                ContentUnavailableView("Cannot List \(kind.title)", systemImage: "lock", description: Text(reason))
            case let (_, .emptyScope(title, description)):
                ContentUnavailableView(title, systemImage: "tray", description: Text(description))
            case let (_, .noMatches(title, description)):
                ContentUnavailableView {
                    Label(title, systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text(description)
                } actions: {
                    Button("Clear Filter") { filter = "" }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    @ViewBuilder
    private func phaseBanner(_ health: ScopeHealth) -> some View {
        // A failed sign-in is why every watch is reconnecting; say that once, with a way to sign in.
        if session.authFailure != nil {
            AuthExpiredBanner(session: session)
        } else if !health.notices.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(health.notices, id: \.self) { notice in
                    Label(notice.text, systemImage: notice.kind == .stale ? "clock.arrow.circlepath" : "xmark.octagon")
                        .lineLimit(1)
                        .help(notice.text)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .background(.orange.opacity(0.15))
        }
    }
}
