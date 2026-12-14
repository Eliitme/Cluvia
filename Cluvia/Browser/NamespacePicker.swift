import SwiftUI

/// Toolbar menu selecting all namespaces or any subset.
struct NamespacePicker: View {
    @Bindable var session: ClusterSession

    var body: some View {
        Menu {
            Button {
                session.selectedNamespaces = []
            } label: {
                if session.selectedNamespaces.isEmpty { Label("All Namespaces", systemImage: "checkmark") } else { Text("All Namespaces") }
            }
            Divider()
            ForEach(session.namespaces, id: \.self) { namespace in
                Toggle(namespace, isOn: Binding(
                    get: { session.selectedNamespaces.contains(namespace) },
                    set: { selected in
                        if selected { session.selectedNamespaces.insert(namespace) } else { session.selectedNamespaces.remove(namespace) }
                    }
                ))
            }
        } label: {
            // The name, not just an icon: which namespaces are shown should be visible without opening the menu.
            Label(title, systemImage: "square.stack.3d.up").labelStyle(.titleAndIcon)
        }
        .fixedSize()
        .help(session.selectedNamespaces.isEmpty ? "Showing all namespaces"
            : "Showing namespaces: \(session.selectedNamespaces.sorted().joined(separator: ", "))")
    }

    private var title: String {
        let selected = session.selectedNamespaces.sorted()
        return switch selected.count {
        case 0: "All Namespaces"
        case 1, 2: selected.joined(separator: ", ")
        default: "\(selected.count) Namespaces"
        }
    }
}
