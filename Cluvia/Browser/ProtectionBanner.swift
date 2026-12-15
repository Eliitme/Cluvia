import SwiftUI

/// Persistent strip naming the context and its protection level, shown above the browser whenever the level is not
/// Normal. Text and symbol carry the meaning; the tint only repeats it.
struct ProtectionBanner: View {
    let protection: ContextProtection
    @State private var showsBreakGlass = false

    var body: some View {
        if protection.level != .normal {
            HStack(spacing: 8) {
                Image(systemName: protection.breakGlass == nil ? protection.level.symbol : "lock.open.trianglebadge.exclamationmark")
                    .accessibilityHidden(true)
                content
                Spacer(minLength: 8)
                actions
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(tint.opacity(0.14))
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .sheet(isPresented: $showsBreakGlass) { BreakGlassSheet(protection: protection) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let breakGlass = protection.breakGlass {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text("\(protection.contextName): changes unlocked for \(remaining(until: breakGlass.ends, now: timeline.date))")
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            Text(breakGlass.reason).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        } else {
            Text("\(protection.contextName): \(protection.level.title)").fontWeight(.semibold)
            Text(protection.level.summary).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if protection.breakGlass != nil {
            Button("Lock Again") { protection.endBreakGlass() }.controlSize(.small)
        } else if protection.level == .readOnly {
            Button("Unlock Temporarily…") { showsBreakGlass = true }
                .controlSize(.small)
                .help("Allow changes for 15 minutes after giving a reason and authenticating")
        }
    }

    private var tint: Color {
        protection.breakGlass != nil ? .red : protection.level == .readOnly ? .blue : .orange
    }

    private func remaining(until end: Date, now: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Reason and device-owner authentication before a read-only context allows changes for 15 minutes.
struct BreakGlassSheet: View {
    let protection: ContextProtection
    @State private var reason = ""
    @State private var failed = false
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Unlock \(protection.contextName) for 15 minutes?", systemImage: "lock.open.trianglebadge.exclamationmark")
                .font(.title3.weight(.semibold))
            Text("Changes, shells and port-forwards are allowed until the time runs out or you lock the context again. Your access on the cluster does not change.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Reason, e.g. the incident or ticket", text: $reason, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            if failed { Label("Authentication failed.", systemImage: "xmark.octagon").foregroundStyle(.red) }
            HStack {
                Text("At least \(ContextProtection.minimumReasonLength) characters").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Unlock") {
                    busy = true
                    Task {
                        if await protection.authenticate("unlock changes on \(protection.contextName)") {
                            protection.startBreakGlass(reason: trimmed)
                            dismiss()
                        } else {
                            failed = true
                        }
                        busy = false
                    }
                }
                .disabled(busy || trimmed.count < ContextProtection.minimumReasonLength)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
