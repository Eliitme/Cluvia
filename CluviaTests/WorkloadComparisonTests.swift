import Foundation
import KubeKit
import Testing
@testable import Cluvia

struct WorkloadComparisonTests {
    /// A Deployment as the API server returns it, with `container` as its only container.
    static func deployment(namespace: String = "staging", uid: String = "c19f7d18-f074-41f9-83b0-17febf3f306a",
                           revision: String = "1", container: String) throws -> JSONValue {
        try JSONValue.parse(Data(#"""
            {"apiVersion":"apps/v1","kind":"Deployment",
             "metadata":{"name":"checkout","namespace":"\#(namespace)","uid":"\#(uid)","resourceVersion":"5\#(revision)9",
              "generation":\#(revision),"creationTimestamp":"2026-12-14T01:40:45Z","labels":{"app":"checkout"},
              "annotations":{"deployment.kubernetes.io/revision":"\#(revision)"}},
             "spec":{"replicas":2,"selector":{"matchLabels":{"app":"checkout"}},
              "template":{"metadata":{"labels":{"app":"checkout"}},"spec":{"containers":[\#(container)]}}},
             "status":{"replicas":2,"readyReplicas":2,"observedGeneration":\#(revision)}}
            """#.utf8))
    }

    static let container = #"""
        {"name":"app","image":"registry.example.com/checkout:2.4.1","args":["--port","8080"],
         "env":[{"name":"LOG_LEVEL","value":"info"},
                {"name":"DB_PASSWORD","valueFrom":{"secretKeyRef":{"name":"checkout-db","key":"password"}}}],
         "envFrom":[{"configMapRef":{"name":"checkout-config"}}],
         "readinessProbe":{"httpGet":{"path":"/healthz","port":8080},"periodSeconds":5},
         "resources":{"requests":{"cpu":"100m","memory":"128Mi"},"limits":{"memory":"256Mi"}}}
        """#

    @Test func aProbeOnlyDifferenceIsTheOneDifferingRow() throws {
        let left = try Self.deployment(container: Self.container)
        let right = try Self.deployment(namespace: "production",
                                        container: Self.container.replacingOccurrences(of: #""periodSeconds":5"#, with: #""periodSeconds":30"#))
        let rows = WorkloadComparison.rows(left, right)
        #expect(!WorkloadComparison.equivalent(rows))
        let differing = rows.filter(\.differs)
        #expect(differing.map(\.field) == ["readinessProbe"])
        #expect(differing.first?.scope == "container app")
        #expect(differing.first?.left?.contains(#""periodSeconds":5"#) == true)
        #expect(differing.first?.right?.contains(#""periodSeconds":30"#) == true)
    }

    @Test func identicalSpecsWithDifferentIdentityAreEquivalent() throws {
        let left = try Self.deployment(container: Self.container)
        let right = try Self.deployment(namespace: "production", uid: "0a3c9e51-8d2f-4b7e-9c1a-6f5e4d3c2b1a", revision: "7",
                                        container: Self.container)
        #expect(WorkloadComparison.equivalent(WorkloadComparison.rows(left, right)))

        let yaml = { (object: JSONValue, generated: Bool) in
            try YAMLRenderer.yaml(WorkloadComparison.manifest(object, includeGenerated: generated))
        }
        #expect(try yaml(left, false) == yaml(right, false))
        #expect(try !yaml(left, false).contains("uid"))
        #expect(try yaml(left, true) != yaml(right, true))
    }

    @Test func fieldsNameWhereEnvironmentComesFrom() throws {
        let rows = WorkloadComparison.rows(try Self.deployment(container: Self.container), try Self.deployment(container: Self.container))
        let value = { (field: String) in rows.first { $0.field == field }?.left }
        #expect(rows.first?.field == "image")
        #expect(value("args") == "--port 8080")
        #expect(value("env LOG_LEVEL") == "info")
        #expect(value("env DB_PASSWORD") == "Secret checkout-db, key password")
        #expect(value("envFrom") == "ConfigMap checkout-config")
        #expect(value("requests cpu") == "100m")
        #expect(value("limits memory") == "256Mi")
        #expect(value("livenessProbe") == nil)
    }

    @Test func aContainerOnOneSideOnlyShowsAsNotSet() throws {
        let sidecar = #"{"name":"proxy","image":"envoyproxy/envoy:v1.31"}"#
        let left = try Self.deployment(container: Self.container)
        let right = try Self.deployment(container: Self.container + "," + sidecar)
        let differing = WorkloadComparison.rows(left, right).filter(\.differs)
        #expect(differing.map(\.scope) == ["container proxy"])
        #expect(differing.first?.left == nil)
        #expect(differing.first?.right == "envoyproxy/envoy:v1.31")
    }

    @Test func secretReferencesToAnotherKeyDiffer() throws {
        let left = try Self.deployment(container: Self.container)
        let right = try Self.deployment(container: Self.container.replacingOccurrences(of: #""key":"password""#, with: #""key":"pw""#))
        let differing = WorkloadComparison.rows(left, right).filter(\.differs)
        #expect(differing.map(\.field) == ["env DB_PASSWORD"])
        #expect(differing.first?.right == "Secret checkout-db, key pw")
    }
}
