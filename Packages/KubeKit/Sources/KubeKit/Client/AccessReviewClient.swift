import Foundation

/// What the API server says the current user may do in one namespace.
public struct RulesReview: Sendable, Equatable {
    public var rules: [ResourceRule]
    /// True when an authorizer (a webhook, for example) cannot list its rules, so a missing rule proves nothing.
    public var incomplete: Bool
    public var evaluationError: String?

    public init(rules: [ResourceRule], incomplete: Bool = false, evaluationError: String? = nil) {
        self.rules = rules
        self.incomplete = incomplete
        self.evaluationError = evaluationError
    }

    public func permits(_ requirement: AccessRequirement) -> Bool {
        RuleMatcher.permits(rules, requirement)
    }
}

/// The API server's answer to one `SelfSubjectAccessReview`.
public struct AccessDecision: Sendable, Equatable {
    public var allowed: Bool
    /// True when an authorizer denied the request outright; false with `allowed` false means none allowed it.
    public var denied: Bool
    public var reason: String?
    /// Set when an authorizer failed (a webhook timing out, for example); `allowed` false then means no answer.
    public var evaluationError: String?

    public init(allowed: Bool, denied: Bool = false, reason: String? = nil, evaluationError: String? = nil) {
        self.allowed = allowed
        self.denied = denied
        self.reason = reason
        self.evaluationError = evaluationError
    }

    /// The server refused, as opposed to failing to decide.
    public var isRefusal: Bool {
        !allowed && (denied || evaluationError == nil)
    }
}

/// Asks the API server about the current user's own permissions. Both reviews are POSTs a read-only context allows.
public protocol AccessReviewing: Sendable {
    func rules(namespace: String) async throws -> RulesReview
    func check(_ requirement: AccessRequirement, namespace: String?) async throws -> AccessDecision
}

public struct AccessReviewClient: AccessReviewing {
    static let rulesPath = "/apis/authorization.k8s.io/v1/selfsubjectrulesreviews"
    static let accessPath = "/apis/authorization.k8s.io/v1/selfsubjectaccessreviews"

    public let transport: KubeTransport

    public init(transport: KubeTransport) {
        self.transport = transport
    }

    public func rules(namespace: String) async throws -> RulesReview {
        let body = try JSONEncoder().encode(RulesRequest(spec: .init(namespace: namespace)))
        return try Self.decodeRules(try await post(Self.rulesPath, body: body))
    }

    public func check(_ requirement: AccessRequirement, namespace: String?) async throws -> AccessDecision {
        let attributes = AccessRequest.Attributes(
            namespace: namespace, verb: requirement.verb, group: requirement.group, resource: requirement.resource,
            subresource: requirement.subresource, name: requirement.name
        )
        let body = try JSONEncoder().encode(AccessRequest(spec: .init(resourceAttributes: attributes)))
        return try Self.decodeDecision(try await post(Self.accessPath, body: body))
    }

    static func decodeRules(_ data: Data) throws -> RulesReview {
        let status = try JSONDecoder().decode(Response<RulesStatus>.self, from: data).status
        return RulesReview(rules: status.resourceRules ?? [], incomplete: status.incomplete ?? false, evaluationError: status.evaluationError)
    }

    static func decodeDecision(_ data: Data) throws -> AccessDecision {
        let status = try JSONDecoder().decode(Response<AccessStatus>.self, from: data).status
        return AccessDecision(allowed: status.allowed, denied: status.denied ?? false, reason: status.reason, evaluationError: status.evaluationError)
    }

    private func post(_ path: String, body: Data) async throws -> Data {
        try await transport.data(KubeRequest(method: "POST", path: path, body: body, contentType: "application/json")).0
    }

    private struct RulesRequest: Encodable {
        let apiVersion = "authorization.k8s.io/v1", kind = "SelfSubjectRulesReview"
        let spec: Spec
        struct Spec: Encodable { let namespace: String }
    }

    private struct AccessRequest: Encodable {
        let apiVersion = "authorization.k8s.io/v1", kind = "SelfSubjectAccessReview"
        let spec: Spec
        struct Spec: Encodable { let resourceAttributes: Attributes }
        struct Attributes: Encodable {
            let namespace: String?, verb: String, group: String, resource: String, subresource: String?, name: String?
        }
    }

    private struct Response<Status: Decodable>: Decodable { let status: Status }

    private struct RulesStatus: Decodable {
        let resourceRules: [ResourceRule]?
        let incomplete: Bool?
        let evaluationError: String?
    }

    private struct AccessStatus: Decodable {
        let allowed: Bool
        let denied: Bool?
        let reason: String?
        let evaluationError: String?
    }
}
