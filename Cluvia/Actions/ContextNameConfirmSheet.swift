import SwiftUI

/// Typing the context name before an operation on a Confirm-level context. The operation runs after the sheet
/// closes (`ClusterSession.runConfirmedRequest`).
struct ContextNameConfirmSheet: View {
    let request: ProtectedRequest
    let contextName: String
    let confirm: () -> Void
    @State private var typed = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(request.title.replacingOccurrences(of: "…", with: ""), systemImage: request.symbol)
                .font(.title3.weight(.semibold))
            if let target = request.target { Text(target).fontWeight(.medium).textSelection(.enabled) }
            Text("\(contextName) asks for confirmation before changes, shells and port-forwards. Type the context name to continue.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ContextNameField(contextName: contextName, typed: $typed)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Continue") {
                    confirm()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!ContextNameField.matches(typed, contextName))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

/// A field that must hold the exact context name; used where a Confirm-level context guards an operation.
struct ContextNameField: View {
    let contextName: String
    @Binding var typed: String

    /// Exact match: a typo, an extra space or a different case keeps the operation blocked.
    static func matches(_ typed: String, _ contextName: String) -> Bool {
        typed == contextName
    }

    var body: some View {
        TextField(contextName, text: $typed)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .accessibilityLabel("Context name")
    }
}

/// Protection check inside a sheet that already confirms its own operation (Helm, rollout rollback): nothing at
/// Normal, the context-name field at Confirm, the reason at Read-only.
struct ProtectionGateView: View {
    let verdict: ProtectionVerdict
    let contextName: String
    @Binding var typed: String

    static func isSatisfied(_ verdict: ProtectionVerdict, typed: String, contextName: String) -> Bool {
        switch verdict {
        case .allowed: true
        case .confirm: ContextNameField.matches(typed, contextName)
        case .blocked: false
        }
    }

    var body: some View {
        switch verdict {
        case .allowed:
            EmptyView()
        case .confirm:
            VStack(alignment: .leading, spacing: 6) {
                Text("Type the context name to continue.").foregroundStyle(.secondary)
                ContextNameField(contextName: contextName, typed: $typed)
            }
        case let .blocked(reason):
            Label(reason, systemImage: ProtectionLevel.readOnly.symbol).foregroundStyle(.secondary)
        }
    }
}
