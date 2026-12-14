import KubeKit
import Testing
@testable import Cluvia

@MainActor
struct WorkloadLogContainerTests {
    typealias Source = LogViewModel.Source

    static let sources = [
        Source(pod: "web-1", namespace: "prod", container: "web", available: ["web", "proxy"]),
        Source(pod: "web-2", namespace: "prod", container: "web", available: ["web"]),
        Source(pod: "web-3", namespace: "prod", container: "web", available: ["web", "proxy"]),
    ]

    @Test func chosenSidecarStreamsOnlyFromPodsThatHaveIt() {
        let plan = LogViewModel.plan(Self.sources, choice: "proxy")
        #expect(plan.streams.map(\.index) == [0, 2])
        #expect(plan.streams.allSatisfy { $0.container == "proxy" })
        #expect(plan.missing == [1])
    }

    @Test func noChoiceKeepsEachPodsDefault() {
        let plan = LogViewModel.plan(Self.sources, choice: "")
        #expect(plan.streams.map(\.container) == ["web", "web", "web"])
        #expect(plan.missing.isEmpty)
    }

    @Test func singlePodStreamsTheChosenContainer() {
        let single = [Source(pod: "api", namespace: "prod")]
        #expect(LogViewModel.plan(single, choice: "sidecar").streams.map(\.container) == ["sidecar"])
        #expect(LogViewModel.plan(single, choice: "").streams.map(\.container) == [nil])
    }

    @Test func containerChoicesAreTheUnionAcrossPods() {
        func pod(_ containers: [String], init initContainers: [String] = []) -> Unstructured {
            Unstructured(.object(["spec": .object([
                "containers": .array(containers.map { .object(["name": .string($0)]) }),
                "initContainers": .array(initContainers.map { .object(["name": .string($0)]) }),
            ])]))
        }
        let choices = LogViewModel.containers(across: [pod(["web"], init: ["migrate"]), pod(["web", "proxy"])])
        #expect(choices.map(\.name) == ["web", "migrate", "proxy"])
        #expect(choices.map(\.role) == [nil, "init", nil])
    }
}
