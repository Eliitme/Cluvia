import Foundation
import KubeKit
import Observation

/// Whether the current user may run an action, as far as the API server has said.
enum PermissionVerdict: Equatable {
    case allowed
    case denied(reason: String)
    /// Not asked yet, or the review failed: the action stays available and the server decides.
    case unknown

    var deniedReason: String? {
        if case let .denied(reason) = self { reason } else { nil }
    }
}

/// The current user's permissions on one cluster, from `SelfSubjectRulesReview` per namespace and
/// `SelfSubjectAccessReview` per requirement. Only used to explain disabled actions; the server still decides.
///
/// An action is shown disabled only when an access review refuses it. A rules review that lacks a rule proves
/// nothing: webhook authorizers (cloud IAM) cannot list their rules.
@MainActor @Observable
final class PermissionModel {
    /// After this long an access review is asked again the next time its action appears; until the new answer
    /// arrives the previous one stays on screen.
    static let decisionLifetime: Duration = .seconds(300)

    /// Bumped on reset, so views ask again and answers from a previous connection are dropped.
    private(set) var generation = 0
    private var rules: [String: RulesReview] = [:]
    private var decisions: [ScopedRequirement: (decision: AccessDecision, expires: ContinuousClock.Instant)] = [:]
    @ObservationIgnored private var reviewer: (any AccessReviewing)?
    // Unstructured tasks: a view that disappears mid-review must not cancel an answer other views are waiting for.
    @ObservationIgnored private var rulesTasks: [String: Task<RulesReview?, Never>] = [:]
    @ObservationIgnored private var checkTasks: [ScopedRequirement: Task<AccessDecision?, Never>] = [:]
    @ObservationIgnored private let now: () -> ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
    }

    /// Forgets every answer; called on connect (new context or credentials), disconnect and Refresh.
    func reset(reviewer: (any AccessReviewing)?) {
        self.reviewer = reviewer
        rulesTasks.values.forEach { $0.cancel() }
        checkTasks.values.forEach { $0.cancel() }
        rulesTasks = [:]
        checkTasks = [:]
        rules = [:]
        decisions = [:]
        generation += 1
    }

    func refresh() {
        reset(reviewer: reviewer)
    }

    func verdict(for requirements: [ScopedRequirement]) -> PermissionVerdict {
        var result = PermissionVerdict.allowed
        for scoped in requirements {
            if let namespace = scoped.namespace, rules[namespace]?.permits(scoped.requirement) == true { continue }
            guard let decision = decisions[scoped]?.decision else {
                result = .unknown
                continue
            }
            if !decision.allowed { return .denied(reason: Self.reason(scoped)) }
        }
        return result
    }

    /// Loads what `verdict(for:)` needs: one rules review per namespace, then an access review for each requirement
    /// the rules do not grant. A review already running is awaited, not sent again.
    func prepare(_ requirements: [ScopedRequirement]) async {
        guard let reviewer else { return }
        let generation = generation
        let namespaces = Set(requirements.compactMap(\.namespace)).filter { rules[$0] == nil }
        for namespace in namespaces {
            rulesTasks[namespace] = rulesTasks[namespace] ?? Task { try? await reviewer.rules(namespace: namespace) }
        }
        for namespace in namespaces {
            guard let task = rulesTasks[namespace] else { continue }
            let review = await task.value
            guard generation == self.generation else { return }
            rulesTasks[namespace] = nil
            // A failed review is not kept, so the next prepare asks again; this one falls back to access reviews.
            if let review { rules[namespace] = review }
        }

        let current = now()
        let unresolved = Set(requirements).filter { scoped in
            !(scoped.namespace.flatMap { rules[$0] }?.permits(scoped.requirement) ?? false)
                && (decisions[scoped].map { $0.expires <= current } ?? true)
        }
        for scoped in unresolved {
            checkTasks[scoped] = checkTasks[scoped] ?? Task { try? await reviewer.check(scoped.requirement, namespace: scoped.namespace) }
        }
        for scoped in unresolved {
            guard let task = checkTasks[scoped] else { continue }
            let decision = await task.value
            guard generation == self.generation else { return }
            checkTasks[scoped] = nil
            // An authorizer that failed to decide is no answer: the action stays available.
            guard let decision, decision.allowed || decision.isRefusal else { continue }
            decisions[scoped] = (decision, now() + Self.decisionLifetime)
        }
    }

    static func reason(_ scoped: ScopedRequirement) -> String {
        let place = scoped.namespace.map { " in \($0)" } ?? ""
        return "Missing \(scoped.requirement)\(place)."
    }
}
