import KubeKit

extension LogViewModel {
    struct ContainerChoice: Hashable {
        let name: String
        let role: String?
    }

    /// Containers of a pod, including init and ephemeral ones.
    static func containers(of pod: Unstructured) -> [ContainerChoice] {
        let spec = pod.json["spec"]
        func names(_ key: String, role: String?) -> [ContainerChoice] {
            (spec?[key]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }.map { ContainerChoice(name: $0, role: role) }
        }
        return names("containers", role: nil) + names("initContainers", role: "init") + names("ephemeralContainers", role: "ephemeral")
    }

    /// Containers of several pods, each name once, in the order first seen.
    static func containers(across pods: [Unstructured]) -> [ContainerChoice] {
        var seen = Set<String>()
        return pods.flatMap(containers(of:)).filter { seen.insert($0.name).inserted }
    }

    /// Which container each source streams. An empty choice streams each source's own container (a pod's default,
    /// or nil to let the server pick); a named container streams from the pods that have it, and the rest are
    /// listed as missing.
    static func plan(_ sources: [Source], choice: String) -> (streams: [(index: Int, container: String?)], missing: [Int]) {
        var streams: [(index: Int, container: String?)] = []
        var missing: [Int] = []
        for (index, source) in sources.enumerated() {
            if choice.isEmpty {
                streams.append((index, source.container))
            } else if source.available.isEmpty || source.available.contains(choice) {
                streams.append((index, choice))
            } else {
                missing.append(index)
            }
        }
        return (streams, missing)
    }
}
