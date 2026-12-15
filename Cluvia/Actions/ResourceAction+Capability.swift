/// What an action does to the cluster, which decides how a protected context treats it.
enum ActionCapability: Equatable {
    /// Reads objects or streams logs.
    case read
    /// Changes or deletes objects.
    case write
    /// Runs commands inside a container.
    case exec
    /// Opens a network path from this Mac into a pod.
    case portForward
    /// Creates a privileged pod on a node and opens a shell in it.
    case nodeShell
}

extension ResourceAction {
    /// No `default`: a new action must be classified before it compiles.
    var capability: ActionCapability {
        switch self {
        case .logs, .compare, .rolloutHistory: .read
        case .shell: .exec
        case .portForward: .portForward
        case .nodeShell: .nodeShell
        case .edit, .scale, .restart, .pause, .resume, .trigger, .cordon, .uncordon, .drain, .delete: .write
        }
    }
}
