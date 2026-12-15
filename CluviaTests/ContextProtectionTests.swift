import Foundation
import KubeKit
import Testing
@testable import Cluvia

@MainActor
struct ContextProtectionTests {
    static func tempStore() -> (AppSettingsStore, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/settings.json")
        return (AppSettingsStore(fileURL: file), file)
    }

    static func protection(_ level: ProtectionLevel, portForward: Bool = false, store: AppSettingsStore? = nil,
                           duration: Duration = ContextProtection.breakGlassDuration) -> ContextProtection {
        let store = store ?? tempStore().0
        store.setProtection(ContextProtectionSetting(level: level, allowsPortForward: portForward), for: "prod")
        return ContextProtection(contextName: "prod", settings: store, breakGlassDuration: duration)
    }

    /// Read-only allows exactly the actions that only read; every other action is turned off with a reason.
    @Test(arguments: ResourceAction.allCases) func readOnlyMapping(_ action: ResourceAction) {
        let verdict = Self.protection(.readOnly).verdict(for: action)
        if [.logs, .compare, .rolloutHistory].contains(action) {
            #expect(verdict == .allowed)
        } else {
            #expect(verdict.blockedReason?.contains("prod is read-only") == true)
        }
    }

    @Test(arguments: ResourceAction.allCases) func confirmAndNormalMapping(_ action: ResourceAction) {
        #expect(Self.protection(.normal).verdict(for: action) == .allowed)
        #expect(Self.protection(.confirm).verdict(for: action) == (action.capability == .read ? .allowed : .confirm))
    }

    @Test func portForwardExceptionOnlyOpensPortForward() {
        let protection = Self.protection(.readOnly, portForward: true)
        #expect(protection.verdict(for: ResourceAction.portForward) == .allowed)
        #expect(protection.verdict(for: .shell).blockedReason != nil)
        #expect(protection.requestPolicy == .readOnly(allowPortForward: true))
    }

    @Test func requestPolicyFollowsLevel() {
        #expect(Self.protection(.normal).requestPolicy == .allowAll)
        #expect(Self.protection(.confirm).requestPolicy == .allowAll)
        #expect(Self.protection(.readOnly).requestPolicy == .readOnly(allowPortForward: false))
    }

    @Test func contextNameMustMatchExactly() {
        #expect(ContextNameField.matches("prod", "prod"))
        #expect(!ContextNameField.matches("prd", "prod"))
        #expect(!ContextNameField.matches("prod ", "prod"))
        #expect(!ContextNameField.matches("Prod", "prod"))
        #expect(!ProtectionGateView.isSatisfied(.confirm, typed: "pro", contextName: "prod"))
        #expect(ProtectionGateView.isSatisfied(.confirm, typed: "prod", contextName: "prod"))
        #expect(!ProtectionGateView.isSatisfied(.blocked(reason: "x"), typed: "prod", contextName: "prod"))
    }

    @Test func breakGlassNeedsAReasonAndLiftsReadOnly() {
        let protection = Self.protection(.readOnly)
        protection.startBreakGlass(reason: "  short  ")
        #expect(protection.breakGlass == nil)

        protection.startBreakGlass(reason: "INC-4211 payments down")
        #expect(protection.breakGlass?.reason == "INC-4211 payments down")
        #expect(protection.effectiveLevel == .normal)
        #expect(protection.requestPolicy == .allowAll)
        #expect(protection.verdict(for: .delete) == .allowed)

        protection.endBreakGlass()
        #expect(protection.effectiveLevel == .readOnly)
        #expect(protection.verdict(for: .delete).blockedReason != nil)
    }

    @Test func breakGlassOnlyAppliesToReadOnly() {
        let protection = Self.protection(.confirm)
        protection.startBreakGlass(reason: "INC-4211 payments down")
        #expect(protection.breakGlass == nil)
    }

    @Test func breakGlassExpires() async throws {
        let protection = Self.protection(.readOnly, duration: .milliseconds(50))
        protection.startBreakGlass(reason: "INC-4211 payments down")
        #expect(protection.effectiveLevel == .normal)
        for _ in 0..<40 where protection.breakGlass != nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(protection.breakGlass == nil)
        #expect(protection.effectiveLevel == .readOnly)
    }

    /// Locking closes shells (and port-forwards unless allowed), counts the lock and reaches the transport in order.
    @Test func lockingRunsTheLockHookAndUpdatesTheTransport() async throws {
        let protection = Self.protection(.normal)
        var locks: [Bool] = []
        protection.onLock = { locks.append($0) }
        let transport = try KubeTransport(
            serverURL: URL(string: "https://127.0.0.1:9")!, trust: TrustPolicy(),
            credentials: StaticCredentialProvider(user: AuthInfo(token: "t"))
        )
        await protection.attach(transport)
        #expect(await transport.policy == .allowAll)

        protection.setLevel(.readOnly)
        #expect(locks == [true])
        #expect(protection.lockCount == 1)
        protection.startBreakGlass(reason: "INC-4211 payments down")
        protection.endBreakGlass()
        #expect(locks == [true, true])
        #expect(protection.lockCount == 2)
        protection.setAllowsPortForward(true)
        #expect(locks == [true, true, false])
        #expect(protection.lockCount == 2)
        for _ in 0..<40 where await transport.policy != .readOnly(allowPortForward: true) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await transport.policy == .readOnly(allowPortForward: true))

        protection.setLevel(.confirm)
        for _ in 0..<40 where await transport.policy != .allowAll { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await transport.policy == .allowAll)
        #expect(locks.count == 3)
    }

    @Test func revealAsksOnceWithinTheWindowOnReadOnlyOnly() async {
        var prompts = 0
        let readOnly = Self.protection(.readOnly)
        readOnly.authenticate = { _ in prompts += 1; return true }
        let start = Date()
        #expect(await readOnly.authorizeReveal("x", now: start))
        #expect(await readOnly.authorizeReveal("x", now: start.addingTimeInterval(60)))
        #expect(prompts == 1)
        #expect(await readOnly.authorizeReveal("x", now: start.addingTimeInterval(6 * 60)))
        #expect(prompts == 2)

        let denied = Self.protection(.readOnly)
        denied.authenticate = { _ in false }
        #expect(await denied.authorizeReveal("x") == false)

        let normal = Self.protection(.normal)
        normal.authenticate = { _ in Issue.record("Normal contexts must not prompt"); return false }
        #expect(await normal.authorizeReveal("x"))
    }

    @Test func settingSurvivesRelaunchFollowsRenameAndGoesWithDeletion() {
        let (store, file) = Self.tempStore()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        store.setProtection(ContextProtectionSetting(level: .readOnly, allowsPortForward: true), for: "prod")
        #expect(AppSettingsStore(fileURL: file).protection(for: "prod") == ContextProtectionSetting(level: .readOnly, allowsPortForward: true))

        store.moveContext("prod", to: "prod-eu")
        #expect(store.protection(for: "prod") == .default)
        #expect(store.protection(for: "prod-eu").level == .readOnly)

        store.moveContext("prod-eu", to: nil)
        #expect(AppSettingsStore(fileURL: file).settings.protectionByContext.isEmpty)
    }

    @Test func olderSettingsFilesStillLoad() throws {
        let (_, file) = Self.tempStore()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"favoriteContexts": ["a"]}"#.utf8).write(to: file)
        let store = AppSettingsStore(fileURL: file)
        #expect(store.isFavorite("a"))
        #expect(store.protection(for: "a") == .default)
    }

    @Test(arguments: [
        ("prod", true), ("gke_acme_europe-west1_prod-eu", true), ("PRODUCTION", true), ("kind-live", true),
        ("eks-prd-01", true), ("product-api", false), ("delivery", false), ("kind-cluvia-dev", false), ("staging", false),
    ])
    func productionNames(_ name: String, _ expected: Bool) {
        #expect(ContextProtectionSetting.looksLikeProduction(name) == expected)
    }
}
