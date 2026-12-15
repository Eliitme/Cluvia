import Foundation
import KubeKit
import Observation

/// How a protected context treats one action.
enum ProtectionVerdict: Equatable {
    case allowed
    /// Allowed after the user types the context name.
    case confirm
    case blocked(reason: String)

    var blockedReason: String? {
        if case let .blocked(reason) = self { reason } else { nil }
    }
}

/// The protection level of one connected context, including a temporary break-glass unlock, and the request policy
/// it puts on the context's transport.
///
/// The level lives in `AppSettingsStore`, so changing it from the sidebar applies to an open window at once. The
/// break-glass unlock lives here only: it ends with the window, and its reason goes to the action journal.
@MainActor @Observable
final class ContextProtection {
    struct BreakGlass: Equatable {
        let reason: String
        let started: Date
        let ends: Date
    }

    static let breakGlassDuration: Duration = .seconds(15 * 60)
    /// A reason is required so the unlock is deliberate and can be read back later.
    static let minimumReasonLength = 10

    let contextName: String
    private(set) var breakGlass: BreakGlass?
    @ObservationIgnored private let settings: AppSettingsStore
    @ObservationIgnored private let duration: Duration
    @ObservationIgnored private var transport: KubeTransport?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var appliedPolicy: RequestPolicy?
    @ObservationIgnored private var policyUpdate: Task<Void, Never>?
    @ObservationIgnored private var observing = false
    /// Counts lockings, so views that revealed values can hide them again.
    private(set) var lockCount = 0
    /// Closes shells, and port-forwards when the new level does not allow them; set by the session. The argument
    /// says whether port-forwards must stop.
    @ObservationIgnored var onLock: (@MainActor (_ stopPortForwards: Bool) -> Void)?
    /// Until when revealing Secret or Helm values needs no new authentication.
    @ObservationIgnored private var revealAuthorizedUntil: Date?
    /// Asks the device owner to authenticate; replaced in tests.
    @ObservationIgnored var authenticate: @MainActor (String) async -> Bool = DeviceOwnerAuthentication.authenticate

    init(contextName: String, settings: AppSettingsStore, breakGlassDuration: Duration = ContextProtection.breakGlassDuration) {
        self.contextName = contextName
        self.settings = settings
        duration = breakGlassDuration
    }

    var setting: ContextProtectionSetting { settings.protection(for: contextName) }
    var level: ProtectionLevel { setting.level }

    /// The level actions are checked against: a break-glass unlock lifts Read-only for its duration.
    var effectiveLevel: ProtectionLevel {
        level == .readOnly && breakGlass != nil ? .normal : level
    }

    var requestPolicy: RequestPolicy {
        effectiveLevel == .readOnly ? .readOnly(allowPortForward: setting.allowsPortForward) : .allowAll
    }

    /// Secret values and Helm values need the device owner's authentication before they show.
    var requiresAuthenticationToReveal: Bool { effectiveLevel == .readOnly }

    /// True once the device owner has authenticated, or when the context does not require it. One authentication
    /// covers further reveals for a few minutes, so copying several values does not prompt for each.
    func authorizeReveal(_ what: String, now: Date = .now) async -> Bool {
        guard requiresAuthenticationToReveal else { return true }
        if let until = revealAuthorizedUntil, now < until { return true }
        guard await authenticate("show \(what) from \(contextName)") else { return false }
        revealAuthorizedUntil = now.addingTimeInterval(5 * 60)
        return true
    }

    func verdict(for capability: ActionCapability) -> ProtectionVerdict {
        if capability == .read { return .allowed }
        switch effectiveLevel {
        case .normal: return .allowed
        case .confirm: return .confirm
        case .readOnly:
            if capability == .portForward, setting.allowsPortForward { return .allowed }
            return .blocked(reason: Self.blockedReason(capability, contextName: contextName))
        }
    }

    func verdict(for action: ResourceAction) -> ProtectionVerdict {
        verdict(for: action.capability)
    }

    static func blockedReason(_ capability: ActionCapability, contextName: String) -> String {
        let what = switch capability {
        case .read: "Reading"
        case .write: "Changes"
        case .exec: "Shells"
        case .portForward: "Port forwarding"
        case .nodeShell: "Node shells"
        }
        return "\(what) are turned off: \(contextName) is read-only."
    }

    func setLevel(_ level: ProtectionLevel) {
        var setting = setting
        setting.level = level
        settings.setProtection(setting, for: contextName)
        if level != .readOnly { endBreakGlass() }
        applyPolicy()
    }

    func setAllowsPortForward(_ allowed: Bool) {
        var setting = setting
        setting.allowsPortForward = allowed
        settings.setProtection(setting, for: contextName)
        applyPolicy()
    }

    /// Applies the current policy to `transport` and keeps it in step with later changes, including ones made
    /// to the stored level from outside this window. Awaited before the transport's first request, so a read-only
    /// context never sends one unchecked.
    func attach(_ transport: KubeTransport) async {
        self.transport = transport
        let policy = requestPolicy
        appliedPolicy = policy
        await transport.setPolicy(policy)
        if !observing {
            observing = true
            observePolicy()
        }
    }

    func detach() {
        transport = nil
        appliedPolicy = nil
        revealAuthorizedUntil = nil
        expiry?.cancel()
        expiry = nil
        breakGlass = nil
    }

    /// Lifts Read-only for `breakGlassDuration`. The caller authenticates the device owner first.
    func startBreakGlass(reason: String, now: Date = .now) {
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard level == .readOnly, reason.count >= Self.minimumReasonLength else { return }
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        breakGlass = BreakGlass(reason: reason, started: now, ends: now.addingTimeInterval(seconds))
        applyPolicy()
        expiry?.cancel()
        expiry = Task { [weak self, duration] in
            // A continuous clock keeps counting while the Mac sleeps and ignores wall-clock changes.
            try? await Task.sleep(for: duration, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.endBreakGlass()
        }
    }

    func endBreakGlass() {
        expiry?.cancel()
        expiry = nil
        guard breakGlass != nil else { return }
        breakGlass = nil
        applyPolicy()
    }

    /// Puts the current policy on the transport. Updates run one after another, so a quick unlock-then-lock cannot
    /// land in the wrong order. Becoming stricter first runs `onLock`, which closes what the new level no longer
    /// allows (shells, port-forwards) while the old policy still lets their cleanup through.
    private func applyPolicy() {
        let policy = requestPolicy
        guard let transport, policy != appliedPolicy else { return }
        let previous = appliedPolicy
        appliedPolicy = policy
        if case let .readOnly(allowPortForward) = policy {
            if previous == .allowAll {
                lockCount += 1
                revealAuthorizedUntil = nil
            }
            onLock?(!allowPortForward)
        }
        let earlier = policyUpdate
        policyUpdate = Task {
            await earlier?.value
            await transport.setPolicy(policy)
        }
    }

    private func observePolicy() {
        withObservationTracking { _ = requestPolicy } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.applyPolicy()
                self.observePolicy()
            }
        }
    }
}
