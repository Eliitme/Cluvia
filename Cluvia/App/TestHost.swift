import Foundation

/// Unit tests run inside the app (it is their test host). While they do, the app must not read the user's kubeconfig,
/// connect to clusters or present sheets: a sheet over the window changes how navigation behaves under test.
enum TestHost {
    /// Set by xcodebuild and Xcode for the host process of a hosted test bundle.
    static let isRunning = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}
