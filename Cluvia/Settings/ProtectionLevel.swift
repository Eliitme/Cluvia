import Foundation

/// How much a context guards against changes made by mistake from Cluvia. Access itself is enforced by RBAC on the
/// cluster; these levels only change what the app offers and sends.
enum ProtectionLevel: String, Codable, CaseIterable, Identifiable {
    /// Everything the user's RBAC allows.
    case normal
    /// Changes, shells and port-forwards ask for the context name first.
    case confirm
    /// Reading and logs only, like the built-in ClusterRole `view`.
    case readOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: "Normal"
        case .confirm: "Confirm Changes"
        case .readOnly: "Read-Only"
        }
    }

    var symbol: String {
        switch self {
        case .normal: "lock.open"
        case .confirm: "exclamationmark.shield"
        case .readOnly: "lock.shield"
        }
    }

    var summary: String {
        switch self {
        case .normal: "All actions your access allows."
        case .confirm: "Type the context name before changes, shells and port-forwards."
        case .readOnly: "Read and stream logs only. Changes, shells and node shells are turned off."
        }
    }
}

/// A context's protection preferences, stored in `AppSettings` under the context name.
struct ContextProtectionSetting: Codable, Equatable {
    var level: ProtectionLevel = .normal
    /// Read-only contexts can still forward ports, e.g. to reach an internal dashboard.
    var allowsPortForward = false

    static let `default` = ContextProtectionSetting()

    /// Names that usually mean production; such contexts get a one-time suggestion to turn on Confirm.
    static func looksLikeProduction(_ contextName: String) -> Bool {
        contextName.range(of: #"(^|[^a-z])(prod|prd|production|live)([^a-z]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
