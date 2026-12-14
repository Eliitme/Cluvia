import KubeKit
import SwiftUI

/// Toolbar menu to save the current scope as a named view, open a saved one, or rename and delete them.
struct SavedViewsMenu: View {
    let session: ClusterSession
    let kind: ResourceKind
    let filter: String
    @Environment(ClusterCatalogModel.self) private var catalog
    @Environment(AppSettingsStore.self) private var settings
    @State private var saving = false
    @State private var managing = false

    var body: some View {
        Menu {
            Button("Save Current View…") { saving = true }
            if !settings.savedViews.isEmpty {
                Divider()
                ForEach(settings.savedViews) { view in
                    Button(view.name) { catalog.openView(view, settings: settings) }
                }
                Divider()
                Button("Manage Views…") { managing = true }
            }
        } label: {
            Label("Views", systemImage: "bookmark")
        }
        .help("Saved views: cluster, kind, namespaces and filter")
        .sheet(isPresented: $saving) {
            SaveViewSheet(view: SavedView(
                name: "\(kind.title) · \(FilterSummary.compactScope(session.selectedNamespaces.sorted(), namespaced: kind.namespaced))",
                context: session.contextName, group: kind.gvr.group, resource: kind.gvr.resource,
                namespaces: kind.namespaced ? session.selectedNamespaces.sorted() : [], filter: filter
            ))
        }
        .sheet(isPresented: $managing) { ManageViewsSheet() }
    }
}

private struct SaveViewSheet: View {
    @State var view: SavedView
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Save View", systemImage: "bookmark").font(.title3.weight(.semibold))
            TextField("Name", text: $view.name)
            Text(view.subtitle(kindTitle: nil)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    view.name = view.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    settings.save(view)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(view.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

private struct ManageViewsSheet: View {
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Saved Views", systemImage: "bookmark").font(.title3.weight(.semibold))
            List(settings.savedViews) { view in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Name", text: Binding(get: { view.name }, set: { settings.renameView(view.id, to: $0) }))
                            .textFieldStyle(.plain)
                        Text(view.subtitle(kindTitle: nil)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) { settings.deleteView(view.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help("Delete “\(view.name)”")
                }
            }
            .frame(minHeight: 180)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

/// Shown when a saved view's context is no longer in the kubeconfig: nothing is loaded until a replacement is
/// chosen, and the view is updated to use it.
struct ContextReplacementSheet: View {
    let view: SavedView
    @Environment(ClusterCatalogModel.self) private var catalog
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var replacement: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Context Not Found", systemImage: "questionmark.folder").font(.title3.weight(.semibold))
            Text("View “\(view.name)” uses context \(view.context), which is not in the kubeconfig. "
                + "Choose a context to use instead; the view keeps it.")
                .fixedSize(horizontal: false, vertical: true)
            Picker("Context", selection: $replacement) {
                Text("Choose…").tag(String?.none)
                ForEach(catalog.contexts.map(\.name), id: \.self) { Text($0).tag(Optional($0)) }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open") {
                    guard let replacement else { return }
                    var updated = view
                    updated.context = replacement
                    settings.save(updated)
                    dismiss()
                    catalog.openView(updated, settings: settings)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(replacement == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
