import Foundation
import KubeKit

/// Protection and RBAC combined: what every entry point asks before offering or running an action.
extension ClusterSession {
    /// Why `action` is turned off for `key`, or nil. Protection's reason comes first: it is the one the user can change.
    func blockedReason(_ action: ResourceAction, kind: ResourceKind, key: ObjectKey) -> String? {
        protection.verdict(for: action).blockedReason ?? deniedReason(action, kind: kind, key: key)
    }

    /// Why RBAC refuses `action` on `key`, once an access review has said so.
    func deniedReason(_ action: ResourceAction, kind: ResourceKind, key: ObjectKey) -> String? {
        permissions.verdict(for: accessRequirements(action, kind: kind, key: key)).deniedReason
    }

    func accessRequirements(_ action: ResourceAction, kind: ResourceKind, key: ObjectKey) -> [ScopedRequirement] {
        action.accessRequirements(kind: kind, key: key, connectVerbs: ResourceAction.connectVerbs(serverVersion: serverVersion))
    }

    /// Asks the API server about the actions offered for `key`; called when its action bar or menu appears.
    func preparePermissions(kind: ResourceKind, key: ObjectKey) async {
        await permissions.prepare(ResourceAction.available(for: kind).flatMap { accessRequirements($0, kind: kind, key: key) })
    }
}
