import Foundation
import os

/// Collects the requests that change the cluster while one user action runs, so the action can be recorded with the
/// API server's `Audit-Id` for each request and the warnings it returned.
///
/// Bound with `RequestTrace.$current.withValue(trace) { … }`; every transport call made from that task (and its child
/// tasks) records into it. Reads (`GET`) are not recorded. Request bodies are never kept, since they can hold Secrets.
public final class RequestTrace: Sendable {
    public struct Entry: Sendable, Hashable {
        public let method: String
        public let path: String
        public let dryRun: Bool
        public let statusCode: Int
        /// The API server's id for the matching audit event; absent from servers or proxies that strip it.
        public let auditID: String?
        public let warnings: [APIWarning]
    }

    @TaskLocal public static var current: RequestTrace?

    private let state = OSAllocatedUnfairLock<[Entry]>(initialState: [])

    public init() {}

    public var entries: [Entry] { state.withLock { $0 } }

    func record(_ request: KubeRequest, response: HTTPURLResponse) {
        guard request.method.uppercased() != "GET" else { return }
        let entry = Entry(
            method: request.method.uppercased(),
            path: request.path,
            dryRun: request.query.contains { $0.name == "dryRun" },
            statusCode: response.statusCode,
            auditID: response.value(forHTTPHeaderField: "Audit-Id"),
            warnings: response.apiWarnings
        )
        state.withLock { $0.append(entry) }
    }
}
