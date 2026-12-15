import SwiftUI

/// Hides `content` behind device-owner authentication when the context's protection asks for it (Read-only), and
/// shows it directly otherwise.
struct RevealGate<Content: View>: View {
    /// Completes "Cluvia is trying to show …", e.g. "the values of release web".
    let what: String
    @ViewBuilder let content: () -> Content
    @Environment(ContextProtection.self) private var protection: ContextProtection?
    @State private var authorized = false
    @State private var failed = false

    var body: some View {
        Group {
            if protection?.requiresAuthenticationToReveal != true || authorized {
                content()
            } else {
                hidden
            }
        }
        // Locking the context again hides what was shown.
        .onChange(of: protection?.lockCount) { authorized = false }
    }

    private var hidden: some View {
        VStack(spacing: 10) {
            Label("Hidden on a read-only context", systemImage: ProtectionLevel.readOnly.symbol)
                .foregroundStyle(.secondary)
            Button("Show \(what.prefix(1).uppercased() + what.dropFirst())…") {
                Task { authorized = await protection?.authorizeReveal(what) ?? true; failed = !authorized }
            }
            if failed { Text("Authentication failed.").font(.caption).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// Binding for a "reveal values" toggle: turning it on asks the device owner first where the context requires it;
/// turning it off never does.
@MainActor
func authorizedRevealBinding(_ reveal: Binding<Bool>, protection: ContextProtection?, what: String) -> Binding<Bool> {
    Binding(get: { reveal.wrappedValue }, set: { wanted in
        guard wanted else { reveal.wrappedValue = false; return }
        Task { reveal.wrappedValue = await protection?.authorizeReveal(what) ?? true }
    })
}
