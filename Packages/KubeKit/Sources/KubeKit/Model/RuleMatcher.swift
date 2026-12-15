import Foundation

/// One permission an action needs, in the terms RBAC and `SelfSubjectAccessReview` use.
public struct AccessRequirement: Sendable, Hashable, CustomStringConvertible {
    public let verb: String
    /// Empty for the core group.
    public let group: String
    public let resource: String
    public let subresource: String?
    /// The object's name; nil for `create`, `list` and other requests that address the collection.
    public let name: String?

    public init(verb: String, group: String = "", resource: String, subresource: String? = nil, name: String? = nil) {
        self.verb = verb
        self.group = group
        self.resource = resource
        self.subresource = subresource
        self.name = name
    }

    /// `create pods/exec`, `patch deployments.apps`: the form `kubectl auth can-i` takes.
    public var description: String {
        let resource = subresource.map { "\(self.resource)/\($0)" } ?? self.resource
        return "\(verb) \(group.isEmpty ? resource : "\(resource).\(group)")"
    }
}

/// One rule of a `SelfSubjectRulesReview`, as RBAC states it.
public struct ResourceRule: Sendable, Equatable, Codable {
    public var verbs: [String]
    public var apiGroups: [String]
    public var resources: [String]
    public var resourceNames: [String]

    public init(verbs: [String], apiGroups: [String] = [""], resources: [String], resourceNames: [String] = []) {
        self.verbs = verbs
        self.apiGroups = apiGroups
        self.resources = resources
        self.resourceNames = resourceNames
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        verbs = try container.decodeIfPresent([String].self, forKey: .verbs) ?? []
        apiGroups = try container.decodeIfPresent([String].self, forKey: .apiGroups) ?? []
        resources = try container.decodeIfPresent([String].self, forKey: .resources) ?? []
        resourceNames = try container.decodeIfPresent([String].self, forKey: .resourceNames) ?? []
    }
}

/// Whether RBAC rules grant a requirement, matched the way the API server's RBAC authorizer matches them.
public enum RuleMatcher {
    public static func permits(_ rules: [ResourceRule], _ requirement: AccessRequirement) -> Bool {
        rules.contains { matches($0, requirement) }
    }

    public static func matches(_ rule: ResourceRule, _ requirement: AccessRequirement) -> Bool {
        (rule.verbs.contains("*") || rule.verbs.contains(requirement.verb))
            && (rule.apiGroups.contains("*") || rule.apiGroups.contains(requirement.group))
            && rule.resources.contains { resourceMatches($0, requirement) }
            && (rule.resourceNames.isEmpty || requirement.name.map(rule.resourceNames.contains) == true)
    }

    /// `pods` does not grant `pods/exec`; `*/exec` grants the subresource of any resource.
    private static func resourceMatches(_ ruleResource: String, _ requirement: AccessRequirement) -> Bool {
        if ruleResource == "*" { return true }
        guard let subresource = requirement.subresource else { return ruleResource == requirement.resource }
        return ruleResource == "\(requirement.resource)/\(subresource)" || ruleResource == "*/\(subresource)"
    }
}
