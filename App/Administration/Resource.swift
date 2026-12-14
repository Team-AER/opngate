import OpnGateKit
import SwiftUI

struct ResourceView: View {
    let form: String
    let title: String
    let path: String
    var hostLease: DeviceObservation?
    var body: some View {
        if let api = FormAPI.lookup(form) {
            ResourceList(form: form, title: title, path: path, api: api, hostLease: hostLease)
        }
    }
}

private struct EditTarget: Identifiable {
    let id = UUID()
    let record: String?
    var lease: DeviceObservation?
}

private struct ResourceList: View {
    @Environment(Workspace.self) private var session
    let form: String
    let title: String
    let path: String
    let api: FormAPI
    @State private var records: [JSON] = []
    @State private var target: EditTarget?
    @State private var confirm = false
    @State private var status: String?
    @State private var errorText: String?
    @State private var loading = true
    @State private var page = 1
    @State private var total = 0
    let hostLease: DeviceObservation?
    init(form: String, title: String, path: String, api: FormAPI, hostLease: DeviceObservation?) {
        self.hostLease = hostLease
        let search = hostLease?.hostSearch ?? ""
        self.form = form
        self.title = title
        self.path = path
        self.api = api
        _query = State(initialValue: search)
        _filter = State(initialValue: search)
    }

    @State private var query: String
    @State private var filter: String
    @State private var applying = false
    @State private var refreshID = UUID()
    var editable: Bool { session.canWrite && api.writable }
    var body: some View {
        ConsoleList {
            Section {
                LabeledContent(session.profile.name, value: editable ? "Manage" : "Read only")
                if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
            }
            if form == "IPsec/dialogSPD" { ReportLink("Active policies", "ipsec/spd") }
            if api.collection {
                Section {
                    TextField("Find records", text: $filter).autocorrectionDisabled().textInputAutocapitalization(
                        .never
                    )
                    .submitLabel(.search).onSubmit {
                        page = 1
                        query = filter
                    }
                    .onChange(of: filter) {
                        if filter.isEmpty {
                            query = ""
                            page = 1
                        }
                    }
                    if loading {
                        ProgressView()
                    } else if let errorText {
                        Text(errorText).foregroundStyle(.secondary)
                    } else if records.isEmpty {
                        ContentUnavailableView("No records", systemImage: "tray")
                        if editable, let hostLease, !hostLease.reserved, !hostLease.hostSearch.isEmpty,
                            query == hostLease.hostSearch, hostLease.status != "Expired"
                        {
                            Button("Add host from lease", systemImage: "plus.circle") {
                                target = EditTarget(record: nil, lease: hostLease)
                            }
                        }
                    } else {
                        ForEach(Array(records.enumerated()), id: \.offset) { _, row in
                            let uuid = row["uuid"].text
                            if UUID(uuidString: uuid) != nil && !row["automatic"].flag && !row["locked"].flag
                                && !row["legacy"].flag && !row["internal"].flag
                            {
                                Button {
                                    target = EditTarget(record: uuid)
                                } label: {
                                    RecordLabel(row: row).foregroundStyle(.primary)
                                }
                            } else {
                                NavigationLink {
                                    RecordView(data: row)
                                } label: {
                                    RecordLabel(row: row)
                                }
                            }
                        }
                        if total > 50 { pager($page, total) }
                    }
                } header: {
                    Text("\(total) records")
                }
            } else {
                Button {
                    target = EditTarget(record: nil)
                } label: {
                    Label(editable ? "Edit settings" : "Inspect settings", systemImage: "slider.horizontal.3")
                }
            }
            if editable, let action = api.apply {
                Section {
                    Button("Apply configuration") { confirm = true }.disabled(applying || session.busy)
                        .confirmationDialog(
                            "Apply pending \(api.controller.components(separatedBy:"/")[0]) changes on \(session.profile.name)?",
                            isPresented: $confirm, titleVisibility: .visible
                        ) {
                            Button("Apply", role: .destructive) { Task { await apply(action) } }
                        } message: {
                            Text(
                                "This can activate other administrators’ changes and interrupt connectivity. Verify independent access before continuing."
                            )
                        }
                } footer: {
                    Text("Saving updates the stored configuration. Apply separately when ready.")
                }
            }
            if session.isConnected { WebAdmin(path: path) }
        }.navigationTitle(title)
            .toolbar {
                if api.collection && editable {
                    Button("Add", systemImage: "plus") { target = EditTarget(record: nil) }.disabled(
                        loading || errorText != nil)
                }
            }
            .task(id: "\(refreshID)-\(page)-\(query)") { await refresh() }
            .refreshable { refreshID = UUID() }
            .sheet(item: $target) { item in
                NavigationStack {
                    RecordEditor(form: form, title: title, api: api, record: item.record, lease: item.lease) { message in
                        status = message
                        refreshID = UUID()
                    }
                }
            }
    }

    func refresh() async {
        guard api.collection else { return }
        loading = true
        errorText = nil
        defer { loading = false }
        if session.isConnected {
            do {
                let v = try await session.read(api.search, body: grid(page, query))
                guard case .array = v["rows"] else { throw OperationError.invalid }
                records = v.rows
                total = Int(v["total"].text) ?? records.count
            } catch { if !Task.isCancelled { errorText = error.localizedDescription } }
        }
    }

    func apply(_ path: String) async {
        applying = true
        defer { applying = false }
        do {
            let answer = try await session.mutate(path, title: "Apply " + title)
            let result = answer.first("status", "result").lowercased()
            guard ["ok", "done", "success", "applied", "saved"].contains(result) else { throw OperationError.invalid }
            status = "Apply acknowledged. Verify service health and connectivity."
        } catch { status = error.localizedDescription + " Check the running state before retrying." }
    }
}

struct EditPlan {
    var original: JSON
    var edits: [String: String] = [:]
    func value(_ key: String) -> String { edits[key] ?? original.nested(key).selectedValue }
    var changes: [String: String] { edits.filter { $0.value != original.nested($0.key).selectedValue } }
    var patch: JSON {
        var body: JSON = [:]
        for (key, value) in changes where !JSON.sensitive(key) { body.insert(.string(value), at: key) }
        return body
    }
    func matches(_ response: JSON) -> Bool { changes.allSatisfy { response.nested($0.key).selectedValue == $0.value } }
}

private struct RecordEditor: View {
    let form: String
    let title: String
    let api: FormAPI
    let record: String?
    let lease: DeviceObservation?
    let completion: (String) -> Void
    @Environment(Workspace.self) private var session
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingField: String?
    @State private var plan = EditPlan(original: [:])
    @State private var ready = false
    @State private var busy = false
    @State private var review = false
    @State private var deleting = false
    @State private var errorText: String?
    @State private var stop = false
    @State private var stamp: UUID?
    private var canEdit: Bool { api.writable && session.canWrite && !stop }
    private var fields: [FieldSpec] {
        (AdminCatalog.shared.forms[form] ?? []).filter { field in
            field.safe && (plan.original.nested(field.key) != .null)
        }
    }
    var body: some View {
        Form {
            Section {
                LabeledContent("Target", value: session.profile.name)

                if let errorText { Text(errorText).foregroundStyle(Color.bwCritical) }
                if busy { ProgressView("Checking configuration…") }
            }
            if ready && !stop {
                if review {
                    Section(deleting ? "Delete record" : "Review changes") {
                        if deleting {
                            Text("Remove this record and any dependent entries the appliance deletes with it?")
                            Text(record ?? "").font(.caption.monospaced())
                        } else {
                            ForEach(fields.filter { plan.changes[$0.key] != nil }, id: \.key) { field in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(field.label).font(.headline)
                                    Text(display(plan.original.nested(field.key).selectedValue)).strikethrough()
                                        .foregroundStyle(.secondary)
                                    Text(display(plan.value(field.key))).foregroundStyle(Color.bwPositive)
                                }
                            }
                        }
                    }
                    Section {
                        Button(
                            deleting ? "Confirm deletion" : "Save configuration", role: deleting ? .destructive : nil
                        ) {
                            Task { await submit() }
                        }.disabled(busy || !canEdit)
                    } footer: {
                        Text(
                            "Changes may affect management access. Keep independent access available. Apply service changes separately where required."
                        )
                    }
                } else {
                    Section {
                        ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                            if !canEdit || field.kind == "info" {
                                let raw = plan.value(field.key)
                                let options = plan.original.nested(field.key).fields
                                let value = options.isEmpty ? raw : raw.split(separator: ",").map { item in
                                    options[String(item)]?["value"].text ?? String(item)
                                }.joined(separator: ", ")
                                if !value.isEmpty { CopyValue(field.label, value: value) }
                                else { LabeledContent(field.label, value: "Empty") }
                            } else {
                                control(field)
                            }
                        }
                    } footer: {
                        Text("Only supported, non-secret fields are shown. Use the web admin for additional options.")
                    }
                    if canEdit && record != nil {
                        Button("Delete record", role: .destructive) {
                            deleting = true
                            review = true
                        }
                    }
                }
            } else if !stop && errorText == nil {
                ProgressView()
            }
        }.disabled(busy).navigationTitle(review ? "Review" : title).navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy || !plan.changes.isEmpty)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editingField = nil }.accessibilityIdentifier("record.done")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(review && !stop ? "Edit" : "Close") {
                        if review && !stop {
                            review = false
                            deleting = false
                        } else {
                            dismiss()
                        }
                    }.disabled(busy)
                }
                if canEdit && !review {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Review") {
                            editingField = nil
                            deleting = false
                            review = true
                        }.accessibilityIdentifier("record.review").disabled(!ready || plan.changes.isEmpty)
                    }
                }
            }.task { await load() }
    }

    func display(_ string: String) -> String { string.isEmpty ? "Empty" : string }

    @ViewBuilder func control(_ field: FieldSpec) -> some View {
        let key = field.key
        let value = Binding<String>(get: { plan.value(key) }, set: { plan.edits[key] = $0 })
        let options = plan.original.nested(key).fields
        if field.kind == "checkbox" {
            Toggle(
                field.label,
                isOn: Binding(
                    get: { JSON.string(value.wrappedValue).flag }, set: { value.wrappedValue = $0 ? "1" : "0" }))
        } else if field.kind == "info" {
            LabeledContent(field.label, value: display(value.wrappedValue))
        } else if !options.isEmpty && !field.kind.contains("multiple") {
            Picker(field.label, selection: value) {
                if options[""] == nil { Text("Unset").tag("") }
                ForEach(options.keys.sorted(), id: \.self) { id in Text(options[id]?["value"].text ?? id).tag(id) }
            }.pickerStyle(.navigationLink)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(field.label).font(.caption).foregroundStyle(.secondary)
                TextField(field.label, text: value, axis: .vertical).autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($editingField, equals: key).font(.body.monospaced()).accessibilityIdentifier(
                        "input." + key)
                if field.kind.contains("multiple") {
                    Text("Separate values with commas.").font(.caption2).foregroundStyle(.secondary)
                    if !options.isEmpty {
                        Menu("Select values") {
                            ForEach(options.keys.sorted(), id: \.self) { id in
                                let set = Set(value.wrappedValue.split(separator: ",").map(String.init))
                                Button(
                                    options[id]?["value"].text ?? id,
                                    systemImage: set.contains(id) ? "checkmark.circle" : "circle"
                                ) {
                                    value.wrappedValue = set.symmetricDifference([id]).sorted().joined(separator: ",")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func load() async {
        stamp = session.generation
        do {
            if session.isConnected {
                plan.original = try await session.read(api.route("get", id: record))
            }
            guard !fields.isEmpty else { throw OperationError.invalid }
            if let lease {
                guard form == "Dnsmasq/dialogHostOverride", record == nil, lease.source == .dnsmasq,
                    !lease.hostSearch.isEmpty, DHCPAddress(lease.address) != nil
                else { throw OperationError.invalid }
                let draft = lease.hostDraft
                guard Set(draft.keys).isSubset(of: Set(fields.map(\.key))) else { throw OperationError.invalid }
                plan.edits = draft
            }
            ready = true
        } catch { errorText = error.localizedDescription }
    }

    func submit() async {
        guard canEdit, !busy, ready, stamp == session.generation, deleting ? record != nil : !plan.changes.isEmpty
        else { return }
        busy = true
        defer { busy = false }
        let creating = record == nil && api.collection
        let action = deleting ? "del" : creating ? "add" : "set"
        do {
            let answer = try await session.mutate(
                api.route(action, id: record), body: deleting ? [:] : plan.patch,
                title: (deleting ? "Delete " : "Save ") + title
            ) {
                let fresh = try await session.read(api.route("get", id: record))
                guard !fresh.fields.isEmpty, fresh == plan.original else { throw OperationError.changed }
                if let lease {
                    let table = try await KeaRead.grid(lease.source.path, workspace: session)
                    let matches = DeviceObservation.decode(table, source: .dnsmasq).filter { $0.sameLease(as: lease) }
                    guard matches.count == 1, let match = matches.first, match.status != "Expired", !match.reserved else {
                        throw OperationError.changed
                    }
                    let hosts = try await session.read(api.search, body: grid(1, lease.hostSearch))
                    guard case .array = hosts["rows"], hosts.rows.isEmpty, hosts["total"].text == "0" else {
                        throw OperationError.changed
                    }
                }
            }
            guard stamp == session.generation else { throw OperationError.profile }
            let relayOK = api.controller == "relayd/settings" && answer["status"].text == "ok"
            guard relayOK || answer["result"].text == (deleting ? "deleted" : "saved"),
                answer["validations"].fields.isEmpty
            else {
                let failed = answer["validations"].fields.keys.filter { !JSON.sensitive($0) }.sorted()
                if !failed.isEmpty {
                    errorText = "Check these fields before saving again. " + failed.joined(separator: ", ")
                    review = false
                    return
                }
                throw OperationError.rejected
            }
            let actual = creating ? answer["uuid"].text : record
            guard !creating || UUID(uuidString: actual ?? "") != nil else { throw OperationError.invalid }
            let observed = try await session.read(api.route("get", id: actual))
            guard deleting ? observed == .array([]) : plan.matches(observed) else { throw OperationError.invalid }
            completion(deleting ? "Deletion verified." : "Stored changes verified.")
            dismiss()
        } catch {
            stop = true
            errorText = error.localizedDescription + " Reload and verify the record before trying again."
        }
    }
}
