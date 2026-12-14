import KubeKit
import SwiftUI

/// Compares the selected workload with one in another context or namespace (e.g. staging and production). Only
/// reads: both objects are fetched with a GET and nothing is written to either cluster.
struct CompareWorkloadSheet: View {
    let session: ClusterSession
    let pending: PendingAction
    let catalog: ClusterCatalogModel
    @Environment(\.dismiss) private var dismiss
    @State private var context = ""
    @State private var namespace = ""
    @State private var name = ""
    @State private var mode = Mode.fields
    @State private var allFields = false
    @State private var includeGenerated = false
    @State private var result: (left: JSONValue, right: JSONValue)?
    @State private var comparedWith = ""
    @State private var busy = false
    @State private var error: String?

    enum Mode: String, CaseIterable { case fields = "Fields", manifest = "Full Manifest" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Compare \(pending.kind.kind)", systemImage: ResourceAction.compare.symbol).font(.title3.weight(.semibold))
            TargetSummary(kind: pending.kind, key: pending.key, contextName: session.contextName)
            Form {
                Picker("Compare with context", selection: $context) {
                    ForEach(catalog.contexts) { Text($0.name).tag($0.name) }
                }
                TextField("Namespace", text: $namespace)
                TextField("Name", text: $name)
            }
            .onSubmit { Task { await compare() } }
            if let result {
                HStack {
                    Picker("", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    if mode == .fields {
                        Toggle("Show matching fields", isOn: $allFields)
                    } else {
                        Toggle("Include generated metadata", isOn: $includeGenerated)
                    }
                }
                if mode == .fields { fields(result) } else { manifest(result) }
            } else if busy {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            }
            if let error { Label(error, systemImage: "xmark.octagon").foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Text("Reads both objects; nothing is changed in either cluster.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Close", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Compare") { Task { await compare() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || context.isEmpty || name.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 860)
        .onAppear {
            context = session.contextName
            namespace = pending.key.namespace ?? ""
            name = pending.key.name
        }
    }

    private var rightTitle: String { comparedWith }

    @ViewBuilder
    private func fields(_ result: (left: JSONValue, right: JSONValue)) -> some View {
        let rows = WorkloadComparison.rows(result.left, result.right)
        if WorkloadComparison.equivalent(rows) {
            Label("Equivalent: images, commands, environment, probes and resources match.", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        }
        let shown = allFields ? rows : rows.filter(\.differs)
        if !shown.isEmpty {
            Table(shown) {
                TableColumn("Container") { Text($0.scope) }.width(min: 110, ideal: 140)
                TableColumn("Field") { row in Text(row.field).fontWeight(row.differs ? .semibold : .regular) }
                    .width(min: 110, ideal: 150)
                TableColumn("This (\(session.contextName))") { row in value(row.left, differs: row.differs) }
                TableColumn(rightTitle) { row in value(row.right, differs: row.differs) }
            }
            .frame(minHeight: 260)
        }
    }

    private func value(_ text: String?, differs: Bool) -> some View {
        Text(text ?? "not set")
            .font(.system(.callout, design: .monospaced))
            .foregroundStyle(text == nil ? AnyShapeStyle(.secondary) : differs ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
            .help(text ?? "")
            .textSelection(.enabled)
    }

    @ViewBuilder
    private func manifest(_ result: (left: JSONValue, right: JSONValue)) -> some View {
        let render = { (object: JSONValue) in
            (try? YAMLRenderer.yaml(WorkloadComparison.manifest(object, includeGenerated: includeGenerated))) ?? ""
        }
        DiffListView(lines: LineDiff.hunks(LineDiff.lines(from: render(result.left), to: render(result.right))),
                     emptyText: "The manifests match")
            .frame(minHeight: 260)
        Text("− this object   + \(rightTitle)").font(.caption).foregroundStyle(.secondary)
    }

    private func compare() async {
        guard let client = session.client else { error = "Not connected"; return }
        busy = true
        defer { busy = false }
        do {
            let other = context == session.contextName ? client : DynamicClient(transport: try KubeTransport(context: catalog.resolve(context)))
            let key = ObjectKey(namespace: namespace.isEmpty ? nil : namespace, name: name)
            result = try await WorkloadComparison.fetch(pending.kind.gvr, .init(client: client, key: pending.key), .init(client: other, key: key))
            comparedWith = "\(context) · \(namespace.isEmpty ? name : "\(namespace)/\(name)")"
            error = nil
        } catch {
            result = nil
            self.error = error.localizedDescription
        }
    }
}
