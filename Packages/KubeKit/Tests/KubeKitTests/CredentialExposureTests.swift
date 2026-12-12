import Foundation
import Testing
@testable import KubeKit

/// Credentials must not leak through error text shown in the UI, or through files readable by other local users.
@Suite struct CredentialExposureTests {
    static let secret = "s3cr3t-token-value"

    /// Plugin output that carries a token but cannot be decoded must not echo the token in the error message.
    @Test(arguments: [
        #"{"apiVersion":"client.authentication.k8s.io/v1","status":{"token":"s3cr3t-token-value""#,
        #"{"apiVersion":"client.authentication.k8s.io/v1","status":{"token":["s3cr3t-token-value"]}}"#,
        #"{"apiVersion":"client.authentication.k8s.io/v1","status":"s3cr3t-token-value"}"#,
        #"{"status":{"token":"","clientCertificateData":"s3cr3t-token-value","clientKeyData":"s3cr3t-token-value"}}"#,
        "s3cr3t-token-value",
    ])
    func invalidPluginOutputIsNotEchoed(output: String) async throws {
        do {
            _ = try await ExecCredentialProvider.decode(Data(output.utf8), command: "plugin")
            Issue.record("decoding should fail")
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            #expect(!message.contains(Self.secret), "error text: \(message)")
            #expect(!String(describing: error).contains(Self.secret))
        }
    }

    /// Backups hold the same credentials as the kubeconfig, so they are owner-only even when the kubeconfig itself
    /// was left world-readable.
    @Test func backupsAreOwnerOnlyWhateverTheKubeconfigMode() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config")
        try Data(KubeConfigSetEditingTests.sample.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        var config = try KubeConfigSet.load([url])
        config.setCurrentContext("other")
        try config.save()

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let backups = names.filter { $0.hasPrefix("config.cluvia-backup-") }
        #expect(backups.count == 1)
        for backup in backups {
            let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(backup).path)[.posixPermissions] as? Int
            #expect(mode == 0o600, "\(backup) has mode \(String(mode ?? 0, radix: 8))")
        }
        // The kubeconfig keeps the mode its owner chose; no temporary or lock file is left behind.
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o644)
        #expect(names.allSatisfy { !$0.hasSuffix(".tmp") && !$0.hasSuffix(".lock") })
    }
}
