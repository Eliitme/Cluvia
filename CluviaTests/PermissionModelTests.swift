import Foundation
import KubeKit
import Testing
@testable import Cluvia

/// Answers reviews from fixed tables and counts the requests, standing in for the API server.
final class FakeAccessReviewer: AccessReviewing, @unchecked Sendable {
    private let lock = NSLock()
    private var _rulesCalls: [String] = []
    private var _checkCalls: [ScopedRequirement] = []
    let rules: RulesReview?
    let decide: @Sendable (AccessRequirement) -> AccessDecision?

    init(rules: RulesReview?, decide: @escaping @Sendable (AccessRequirement) -> AccessDecision?) {
        self.rules = rules
        self.decide = decide
    }

    var rulesCalls: [String] { lock.withLock { _rulesCalls } }
    var checkCalls: [ScopedRequirement] { lock.withLock { _checkCalls } }

    func rules(namespace: String) async throws -> RulesReview {
        lock.withLock { _rulesCalls.append(namespace) }
        guard let rules else { throw URLError(.notConnectedToInternet) }
        return rules
    }

    func check(_ requirement: AccessRequirement, namespace: String?) async throws -> AccessDecision {
        lock.withLock { _checkCalls.append(ScopedRequirement(requirement: requirement, namespace: namespace)) }
        guard let decision = decide(requirement) else { throw URLError(.timedOut) }
        return decision
    }
}

extension ResourceAction {
    /// Requirements on a 1.35+ server, where exec and port-forward also need `create`.
    func requirements(kind: ResourceKind, key: ObjectKey) -> [ScopedRequirement] {
        accessRequirements(kind: kind, key: key, connectVerbs: ["create", "get"])
    }
}

@MainActor
struct PermissionModelTests {
    static let deployments = ResourceKind(
        gvr: GroupVersionResource(group: "apps", version: "v1", resource: "deployments"), kind: "Deployment", title: "Deployments",
        namespaced: true, category: .workloads
    )
    static let podKind = ResourceKind(gvr: .pods, kind: "Pod", title: "Pods", namespaced: true, category: .workloads)
    static let pod = ObjectKey(namespace: "payments", name: "api-0")
    static let deployment = ObjectKey(namespace: "payments", name: "api")

    /// What the ClusterRole `view` grants, for the actions in these tests.
    static let viewRules = RulesReview(rules: [
        ResourceRule(verbs: ["get", "list", "watch"], resources: ["pods", "pods/log", "services"]),
        ResourceRule(verbs: ["get", "list", "watch"], apiGroups: ["apps"], resources: ["deployments", "replicasets"]),
    ])

    static func requirements(_ actions: [ResourceAction], _ kind: ResourceKind, _ key: ObjectKey) -> [ScopedRequirement] {
        actions.flatMap { $0.requirements(kind: kind, key: key) }
    }

    @Test func viewerSeesWritesDisabledWithTheMissingPermission() async {
        let reviewer = FakeAccessReviewer(rules: Self.viewRules) { _ in AccessDecision(allowed: false) }
        let model = PermissionModel()
        model.reset(reviewer: reviewer)
        let podActions = ResourceAction.available(for: Self.podKind)
        let deploymentActions = ResourceAction.available(for: Self.deployments)
        await model.prepare(Self.requirements(podActions, Self.podKind, Self.pod))
        await model.prepare(Self.requirements(deploymentActions, Self.deployments, Self.deployment))

        func verdict(_ action: ResourceAction, _ kind: ResourceKind, _ key: ObjectKey) -> PermissionVerdict {
            model.verdict(for: action.requirements(kind: kind, key: key))
        }
        #expect(verdict(.shell, Self.podKind, Self.pod) == .denied(reason: "Missing create pods/exec in payments."))
        #expect(verdict(.edit, Self.deployments, Self.deployment) == .denied(reason: "Missing patch deployments.apps in payments."))
        #expect(verdict(.scale, Self.deployments, Self.deployment).deniedReason != nil)
        #expect(verdict(.delete, Self.deployments, Self.deployment) == .denied(reason: "Missing delete deployments.apps in payments."))
        #expect(verdict(.logs, Self.podKind, Self.pod) == .allowed)
        #expect(verdict(.logs, Self.deployments, Self.deployment) == .allowed)
        // Granted by the rules review, so no access review was sent for reads.
        #expect(!reviewer.checkCalls.contains { ["pods", "pods/log"].contains($0.requirement.resource + ($0.requirement.subresource.map { "/\($0)" } ?? "")) && ["get", "list"].contains($0.requirement.verb) })
    }

    @Test func incompleteRulesReviewDisablesNothingWithoutADeniedAccessReview() async {
        let incomplete = RulesReview(rules: [], incomplete: true, evaluationError: "webhook authorizer does not support user rule resolution")
        for decide: @Sendable (AccessRequirement) -> AccessDecision? in [{ _ in nil }, { _ in AccessDecision(allowed: true) }] {
            let model = PermissionModel()
            model.reset(reviewer: FakeAccessReviewer(rules: incomplete, decide: decide))
            let actions = ResourceAction.available(for: Self.deployments)
            await model.prepare(Self.requirements(actions, Self.deployments, Self.deployment))
            for action in actions {
                #expect(model.verdict(for: action.requirements(kind: Self.deployments, key: Self.deployment)).deniedReason == nil, "\(action)")
            }
        }
    }

    @Test func authorizerErrorsAreNoAnswer() async {
        let reviewer = FakeAccessReviewer(rules: RulesReview(rules: [], incomplete: true)) { _ in
            AccessDecision(allowed: false, evaluationError: "webhook: context deadline exceeded")
        }
        let model = PermissionModel()
        model.reset(reviewer: reviewer)
        let edit = ResourceAction.edit.requirements(kind: Self.deployments, key: Self.deployment)
        await model.prepare(edit)
        #expect(model.verdict(for: edit) == .unknown)
        await model.prepare(edit)
        #expect(reviewer.checkCalls.count == 2) // not cached: asked again
    }

    @Test func connectVerbsFollowTheServerVersion() {
        #expect(ResourceAction.connectVerbs(serverVersion: "v1.34.2") == ["get"])
        #expect(ResourceAction.connectVerbs(serverVersion: "v1.35.0") == ["create", "get"])
        #expect(ResourceAction.connectVerbs(serverVersion: "v1.37.0-gke.1200") == ["create", "get"])
        #expect(ResourceAction.connectVerbs(serverVersion: "v1.30.4-eks-a737599") == ["get"])
        #expect(ResourceAction.connectVerbs(serverVersion: nil) == ["get"])
    }

    @Test func failedReviewsKeepActionsAvailable() async {
        let model = PermissionModel()
        model.reset(reviewer: FakeAccessReviewer(rules: nil) { _ in nil })
        await model.prepare(ResourceAction.shell.requirements(kind: Self.podKind, key: Self.pod))
        #expect(model.verdict(for: ResourceAction.shell.requirements(kind: Self.podKind, key: Self.pod)) == .unknown)
    }

    @Test func reviewsAreCachedPerNamespaceUntilRefresh() async {
        let reviewer = FakeAccessReviewer(rules: Self.viewRules) { _ in AccessDecision(allowed: false) }
        let model = PermissionModel()
        model.reset(reviewer: reviewer)
        let other = ObjectKey(namespace: "billing", name: "api")
        let edit = { (key: ObjectKey) in ResourceAction.edit.requirements(kind: Self.deployments, key: key) }

        await model.prepare(edit(Self.deployment))
        await model.prepare(edit(other))
        await model.prepare(edit(Self.deployment))
        #expect(reviewer.rulesCalls == ["payments", "billing"])
        #expect(reviewer.checkCalls.count == 2)

        model.refresh()
        #expect(model.verdict(for: edit(Self.deployment)) == .unknown)
        await model.prepare(edit(Self.deployment))
        #expect(reviewer.rulesCalls == ["payments", "billing", "payments"])
        #expect(reviewer.checkCalls.count == 3)
    }

    @Test func accessReviewsExpireAfterFiveMinutes() async {
        let start = ContinuousClock.now
        var offset = Duration.zero
        let reviewer = FakeAccessReviewer(rules: RulesReview(rules: [])) { _ in AccessDecision(allowed: false) }
        let model = PermissionModel(now: { start + offset })
        model.reset(reviewer: reviewer)
        let shell = ResourceAction.shell.requirements(kind: Self.podKind, key: Self.pod)

        await model.prepare(shell)
        offset = .seconds(299)
        await model.prepare(shell)
        #expect(reviewer.checkCalls.count == 2) // create and get pods/exec
        #expect(model.verdict(for: shell).deniedReason != nil)

        // The previous answer stays on screen until the new one arrives.
        offset = .seconds(301)
        #expect(model.verdict(for: shell).deniedReason != nil)
        await model.prepare(shell)
        #expect(reviewer.checkCalls.count == 4)
    }

    @Test func answersFromAPreviousConnectionAreDropped() async {
        let reviewer = FakeAccessReviewer(rules: RulesReview(rules: [])) { _ in AccessDecision(allowed: false) }
        let model = PermissionModel()
        model.reset(reviewer: reviewer)
        let shell = ResourceAction.shell.requirements(kind: Self.podKind, key: Self.pod)
        let pending = Task { await model.prepare(shell) }
        model.reset(reviewer: nil)
        await pending.value
        #expect(model.verdict(for: shell) == .unknown)
    }

    @Test func requirementsMirrorTheRequestsEachActionSends() {
        let node = ResourceKind(gvr: GroupVersionResource(group: "", version: "v1", resource: "nodes"), kind: "Node", title: "Nodes",
                                namespaced: false, category: .cluster)
        let nodeKey = ObjectKey(namespace: nil, name: "worker")
        func described(_ action: ResourceAction, _ kind: ResourceKind, _ key: ObjectKey) -> [String] {
            action.requirements(kind: kind, key: key).map { "\($0.requirement)\($0.namespace.map { " @\($0)" } ?? "")" }
        }
        let service = ResourceKind(gvr: GroupVersionResource(group: "", version: "v1", resource: "services"), kind: "Service",
                                   title: "Services", namespaced: true, category: .network)
        #expect(described(.shell, Self.podKind, Self.pod) == ["create pods/exec @payments", "get pods/exec @payments"])
        #expect(described(.portForward, Self.podKind, Self.pod) == ["create pods/portforward @payments", "get pods/portforward @payments"])
        #expect(described(.portForward, service, Self.deployment) == [
            "get services @payments", "list endpointslices.discovery.k8s.io @payments",
            "create pods/portforward @payments", "get pods/portforward @payments",
        ])
        #expect(described(.scale, Self.deployments, Self.deployment) == ["patch deployments.apps @payments"])
        #expect(described(.restart, Self.deployments, Self.deployment) == ["patch deployments.apps @payments"])
        #expect(described(.drain, node, nodeKey) == ["patch nodes", "list pods"])
        #expect(described(.nodeShell, node, nodeKey) == ["create pods @kube-system", "create pods/exec @kube-system", "get pods/exec @kube-system"])
        #expect(described(.compare, Self.deployments, Self.deployment).isEmpty)
        #expect(ResourceAction.shell.requirements(kind: Self.podKind, key: Self.pod).first?.requirement.name == "api-0")
    }
}
