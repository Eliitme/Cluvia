import Foundation

/// `User-Agent` sent with every API request. The API server records it in each audit event's `userAgent`, so
/// a version and platform let cluster operators tell Cluvia's requests apart, by release, in their audit logs.
enum UserAgent {
    static let value = make(
        version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        system: ProcessInfo.processInfo.operatingSystemVersion,
        architecture: architecture
    )

    /// `Cluvia/0.4.0 (macOS 15.2.0; arm64)`; without a bundle version (command-line tests) the name stands alone.
    static func make(version: String?, system: OperatingSystemVersion, architecture: String) -> String {
        let product = version.flatMap { $0.isEmpty ? nil : "Cluvia/\($0)" } ?? "Cluvia"
        let macOS = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        // Header values must be visible ASCII; a malformed bundle version must not break every request.
        let value = "\(product) (macOS \(macOS); \(architecture))"
        return value.allSatisfy { $0.isASCII && !$0.isNewline } ? value : "Cluvia"
    }

    static var architecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }
}
