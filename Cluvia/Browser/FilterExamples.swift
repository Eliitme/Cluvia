import KubeKit

/// Filter examples built from the rows on screen, offered while the filter field is empty. Real values (a status that
/// occurs, a label that exists) show the syntax better than a fixed prompt and always match something.
enum FilterExamples {
    struct Example: Hashable {
        let query: String
        let explanation: String
    }

    static func examples(columns: [ResourceTableColumn], rows: [ResourceTableRow], showNamespace: Bool) -> [Example] {
        var result: [Example] = []
        if let row = rows.first {
            let name = row.object.name
            let prefix = name.split(separator: "-").first.map(String.init) ?? name
            result.append(Example(query: prefix, explanation: "name, label or any column contains “\(prefix)”"))
        }
        if let status = columns.firstIndex(where: { $0.name == "Status" }),
           let value = rows.lazy.compactMap({ $0.cells.indices.contains(status) ? $0.cells[status].displayText : nil })
               .first(where: { !$0.isEmpty }) {
            let term = value.split(separator: " ").first.map { String($0).lowercased() } ?? value.lowercased()
            result.append(Example(query: "status:\(term)", explanation: "only the Status column"))
        }
        if let label = rows.lazy.compactMap({ $0.object.labels.min { $0.key < $1.key } }).first {
            result.append(Example(query: "\(label.key)=\(label.value)", explanation: "objects with this label"))
        }
        if showNamespace, let namespace = rows.lazy.compactMap(\.object.namespace).first {
            result.append(Example(query: "namespace:\(namespace)", explanation: "one namespace, without changing the scope"))
        }
        return result
    }
}
