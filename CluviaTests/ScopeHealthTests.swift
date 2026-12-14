import KubeKit
import Testing
@testable import Cluvia

struct ScopeHealthTests {
    @Test func oneReconnectingNamespaceIsNamedAndItsRowsMarked() {
        let health = ScopeHealth([
            (namespace: "a", phase: .live),
            (namespace: "b", phase: .reconnecting(reason: "connection refused")),
        ])
        #expect(health.staleNamespaces == ["b"])
        #expect(health.notices == [
            .init(kind: .stale, text: "Namespace b: showing last known state while reconnecting. connection refused"),
        ])
        #expect(ScopeHealth.namespaceLabel("a", stale: health.staleNamespaces) == "a")
        #expect(ScopeHealth.namespaceLabel("b", stale: health.staleNamespaces) == "b (stale)")
    }

    @Test func unavailableNamespaceIsReportedEvenWhenOthersHaveRows() {
        let health = ScopeHealth([
            (namespace: "a", phase: .live),
            (namespace: "secret", phase: .failed(reason: "403 Forbidden")),
        ])
        #expect(health.staleNamespaces.isEmpty)
        #expect(health.notices.map(\.text) == ["Namespace secret: unavailable, no rows listed. 403 Forbidden"])
    }

    @Test func recoveryClearsTheNotices() {
        let recovered = ScopeHealth([(namespace: "a", phase: .live), (namespace: "b", phase: .live)])
        #expect(recovered.notices.isEmpty)
        #expect(recovered.staleNamespaces.isEmpty)
        // A fresh list is not a problem worth a banner.
        #expect(ScopeHealth([(namespace: "a", phase: .connecting)]).notices.isEmpty)
    }

    @Test func singleScopeKeepsTheShortWording() {
        let health = ScopeHealth([(namespace: nil, phase: .reconnecting(reason: "timeout"))])
        #expect(health.notices.map(\.text) == ["Showing last known state while reconnecting. timeout"])
        #expect(health.staleNamespaces.isEmpty)
        #expect(ScopeHealth.namespaceLabel(nil, stale: []) == "")
    }
}
