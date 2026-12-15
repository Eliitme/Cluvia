import Foundation
import Testing
@testable import KubeKit

struct AccessReviewDecodingTests {
    static let exec = AccessRequirement(verb: "create", resource: "pods", subresource: "exec", name: "web-0")

    struct Case: Sendable, CustomTestStringConvertible {
        let rule: ResourceRule
        let requirement: AccessRequirement
        let matches: Bool
        var testDescription: String { "\(rule.verbs) \(rule.resources) \(rule.resourceNames) → \(requirement) \(matches)" }
    }

    static let cases: [Case] = [
        Case(rule: ResourceRule(verbs: ["create"], resources: ["pods/exec"]), requirement: exec, matches: true),
        Case(rule: ResourceRule(verbs: ["create"], resources: ["pods"]), requirement: exec, matches: false),
        Case(rule: ResourceRule(verbs: ["create"], resources: ["*/exec"]), requirement: exec, matches: true),
        Case(rule: ResourceRule(verbs: ["*"], apiGroups: ["*"], resources: ["*"]), requirement: exec, matches: true),
        Case(rule: ResourceRule(verbs: ["get"], resources: ["pods/exec"]), requirement: exec, matches: false),
        Case(rule: ResourceRule(verbs: ["create"], apiGroups: ["apps"], resources: ["pods/exec"]), requirement: exec, matches: false),
        Case(rule: ResourceRule(verbs: ["create"], resources: ["pods/exec"], resourceNames: ["web-0"]), requirement: exec, matches: true),
        Case(rule: ResourceRule(verbs: ["create"], resources: ["pods/exec"], resourceNames: ["web-1"]), requirement: exec, matches: false),
        Case(rule: ResourceRule(verbs: ["create"], resources: ["pods"], resourceNames: ["web-0"]),
             requirement: AccessRequirement(verb: "create", resource: "pods"), matches: false),
        Case(rule: ResourceRule(verbs: ["patch"], apiGroups: ["apps"], resources: ["deployments"]),
             requirement: AccessRequirement(verb: "patch", group: "apps", resource: "deployments", name: "web"), matches: true),
        Case(rule: ResourceRule(verbs: ["patch"], apiGroups: ["apps"], resources: ["deployments"]),
             requirement: AccessRequirement(verb: "patch", group: "apps", resource: "deployments", subresource: "scale"), matches: false),
    ]

    @Test(arguments: cases) func ruleMatching(_ example: Case) {
        #expect(RuleMatcher.matches(example.rule, example.requirement) == example.matches)
    }

    @Test func requirementDescriptionNamesGroupAndSubresource() {
        #expect(Self.exec.description == "create pods/exec")
        #expect(AccessRequirement(verb: "patch", group: "apps", resource: "deployments").description == "patch deployments.apps")
    }

    @Test func incompleteRulesReviewDecodes() throws {
        let data = try Data(contentsOf: Bundle.module.resourceURL!.appendingPathComponent("Fixtures/access/rules-review-incomplete.json"))
        let review = try AccessReviewClient.decodeRules(data)
        #expect(review.incomplete)
        #expect(review.evaluationError?.contains("webhook") == true)
        #expect(review.rules.count == 2)
        #expect(review.permits(AccessRequirement(verb: "get", resource: "pods", subresource: "log")))
        #expect(!review.permits(Self.exec))
    }

    @Test func accessDecisionDecodes() throws {
        let denied = try AccessReviewClient.decodeDecision(Data(#"{"status":{"allowed":false,"denied":true,"reason":"blocked by policy"}}"#.utf8))
        #expect(denied == AccessDecision(allowed: false, denied: true, reason: "blocked by policy"))
        let silent = try AccessReviewClient.decodeDecision(Data(#"{"status":{"allowed":false}}"#.utf8))
        #expect(silent == AccessDecision(allowed: false))
        let allowed = try AccessReviewClient.decodeDecision(Data(#"{"status":{"allowed":true,"reason":"RBAC: allowed by ClusterRoleBinding"}}"#.utf8))
        #expect(allowed.allowed)
        let failed = try AccessReviewClient.decodeDecision(Data(#"{"status":{"allowed":false,"evaluationError":"webhook: context deadline exceeded"}}"#.utf8))
        #expect(!failed.allowed && !failed.isRefusal)
        #expect(silent.isRefusal && denied.isRefusal)
    }
}
