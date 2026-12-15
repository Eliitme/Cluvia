import Foundation
import KubeKit

/// An operation on a Confirm-level context, waiting for the user to type the context name.
struct ProtectedRequest: Identifiable {
    let id = UUID()
    let capability: ActionCapability
    let title: String
    let symbol: String
    let target: String?
    let run: @MainActor () -> Void
}

/// Protection checks shared by every entry point that changes the cluster or opens a shell or port-forward.
extension ClusterSession {
    /// Runs `operation` if the context's protection allows it, after the context name is typed at Confirm level,
    /// or reports why it is turned off.
    func guarded(
        _ capability: ActionCapability, title: String, symbol: String, target: String?,
        operation: @escaping @MainActor () -> Void
    ) {
        switch protection.verdict(for: capability) {
        case .allowed:
            operation()
        case .confirm:
            pendingConfirmation = ProtectedRequest(capability: capability, title: title, symbol: symbol, target: target, run: operation)
        case let .blocked(reason):
            actionError = reason
        }
    }

    /// Runs the operation whose context name was typed; called when the confirmation sheet has closed, since
    /// presenting the operation's own sheet while another dismisses can be dropped by SwiftUI.
    func runConfirmedRequest() {
        guard let request = confirmedRequest else { return }
        confirmedRequest = nil
        // The level may have changed while the sheet was open.
        if let reason = protection.verdict(for: request.capability).blockedReason {
            actionError = reason
            return
        }
        request.run()
    }

    func verdict(for action: ResourceAction) -> ProtectionVerdict {
        protection.verdict(for: action)
    }

    /// Offers Confirm once for a context whose name looks like production; never turns it on by itself.
    func offerProtectionIfProduction() {
        guard protection.level == .normal,
              ContextProtectionSetting.looksLikeProduction(contextName),
              !settings.settings.protectionSuggestedContexts.contains(contextName) else { return }
        settings.update { _ = $0.protectionSuggestedContexts.insert(contextName) }
        showsProtectionSuggestion = true
    }
}
