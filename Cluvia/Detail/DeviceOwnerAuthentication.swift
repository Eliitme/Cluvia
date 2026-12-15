import LocalAuthentication

/// Touch ID, or the login password where Touch ID is unavailable, before showing values a protected context guards.
enum DeviceOwnerAuthentication {
    /// `reason` completes the system prompt "Cluvia is trying to …".
    @MainActor
    static func authenticate(_ reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
