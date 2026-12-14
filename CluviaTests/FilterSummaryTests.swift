import KubeKit
import Testing
@testable import Cluvia

struct FilterSummaryTests {
    static func summary(total: Int, visible: Int, query: String = "", namespaces: [String] = [], namespaced: Bool = true) -> FilterSummary {
        FilterSummary(kindTitle: "Pods", total: total, visible: visible, query: query, namespaces: namespaces, namespaced: namespaced)
    }

    @Test func subtitleShowsFilteredCountOnlyWhileFiltering() {
        #expect(Self.summary(total: 12, visible: 12).subtitle == "Pods · 12 · all namespaces")
        #expect(Self.summary(total: 12, visible: 3, query: "web").subtitle == "Pods · 3 of 12 · all namespaces")
        #expect(Self.summary(total: 12, visible: 12, query: "   ").subtitle == "Pods · 12 · all namespaces")
    }

    @Test func subtitleNamesTheScopeCompactly() {
        #expect(Self.summary(total: 3, visible: 3, namespaces: ["prod"]).subtitle == "Pods · 3 · prod")
        #expect(Self.summary(total: 3, visible: 3, namespaces: ["a", "b"]).subtitle == "Pods · 3 · a, b")
        #expect(Self.summary(total: 3, visible: 3, namespaces: ["a", "b", "c"]).subtitle == "Pods · 3 · 3 namespaces")
        #expect(Self.summary(total: 3, visible: 3, namespaces: ["a"], namespaced: false).subtitle == "Pods · 3 · cluster-wide")
    }

    @Test func emptyScopeIsToldApartFromNoMatches() {
        let emptyNamespace = Self.summary(total: 0, visible: 0, query: "web", namespaces: ["prod"])
        #expect(emptyNamespace.empty == .emptyScope(title: "No Pods", description: "There are no Pods in namespace prod."))

        let hidden = Self.summary(total: 12, visible: 0, query: " web ")
        #expect(hidden.empty == .noMatches(title: "No Matches", description: "None of the 12 Pods in all namespaces match “web”."))

        #expect(Self.summary(total: 12, visible: 1, query: "web").empty == nil)
    }

    @Test func scopeNamesNamespacesOrTheCluster() {
        #expect(Self.summary(total: 0, visible: 0, namespaces: ["a", "b"]).scope == "namespaces a, b")
        #expect(Self.summary(total: 0, visible: 0, namespaces: ["a"], namespaced: false).scope == "the cluster")
    }

    @Test func examplesUseValuesFromTheRows() {
        let web = RowFilterTests.row("web-1", status: "Running", labels: ["app": "web", "tier": "front"])
        let examples = FilterExamples.examples(columns: RowFilterTests.columns, rows: [web], showNamespace: true)
        #expect(examples.map(\.query) == ["web", "status:running", "app=web", "namespace:prod"])
        for example in examples {
            #expect(RowFilter(example.query).matches(web, columns: RowFilterTests.columns), "\(example.query)")
        }
        #expect(FilterExamples.examples(columns: RowFilterTests.columns, rows: [], showNamespace: true).isEmpty)
    }
}
