import OpnGateKit
import SwiftUI

struct KeaEditor: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let input: KeaEditorInput
    var refreshed: () -> Void = {}
    @State private var original: JSON?
    @State private var scopeOptions: [String: JSON] = [:]
    @State private var values: [String: String] = [:]
    @State private var message: String?
    @State private var review = false
    @State private var confirmDelete = false
    @State private var busy = false
    @State private var pending = false
    @State private var applied: Date?
    @State private var renewal: KeaRenewal?
    @State private var renewalVerified = false
    @State private var baselineAvailable = true
    @State private var readBack = false
    @State private var generation: UUID?
    @State private var finished = false
    @State private var advanced = false
    @State private var useHardware = false
    @FocusState private var focused: String?
    private var isReservation: Bool { input.collection == .reservation }
    private var alternate: String { input.family == .v4 ? "client_id" : "duid" }
    private var identityKey: String { useHardware ? "hw_address" : alternate }

    private var fields: [KeaField] { input.collection.fields(input.family) }
    private var groups: [String] {
        var seen: Set<String> = []
        return fields.compactMap { field in
            if isReservation && !workspace.canWrite && values[field.id, default: ""].isEmpty { return nil }
            return seen.insert(field.group).inserted ? field.group : nil
        }
    }

    private var patch: JSON {
        var result: JSON = [:]
        for field in fields where changed(field) {
            result.setDHCPValue(.string(draftValue(field)), at: field.id)
        }
        return result
    }

    private var candidate: JSON {
        var result: JSON = [:]
        for field in fields {
            result.setDHCPValue(.string(draftValue(field)), at: field.id)
        }
        return result
    }

    var body: some View {
        Form {
            if let message {
                Section { Label(message, systemImage: "info.circle").foregroundStyle(.secondary) }
            }
            if workspace.canWrite && (pending || applied != nil) { verification }
            if workspace.canWrite && review && !finished {
                reviewSection
            } else if original != nil && !finished {
                if let seed = input.seed {
                    Section("Current lease") {
                        CopyValue("Address", value: seed.displayAddress).monospacedDigit()
                        if !seed.network.isEmpty { CopyValue("Network", value: seed.network) }
                        LabeledContent("Lease", value: seed.status)
                    }
                }
                if isReservation && workspace.canWrite {
                    Section("Assignment") {
                        ForEach(fields.filter { ["ip_address", "prefix", "hostname", "subnet"].contains($0.id) }) {
                            control($0)
                        }
                    }
                    Section("Identify client by") {
                        Picker("Identifier", selection: $useHardware) {
                            Text("MAC address").tag(true)
                            Text(input.family == .v4 ? "Client ID" : "DUID").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: useHardware) { _, _ in
                            if values[identityKey, default: ""].isEmpty, let seed = input.seed {
                                values[identityKey] =
                                    useHardware ? seed.mac : input.family == .v4 ? seed.clientID : seed.duid
                            }
                        }
                        if let field = fields.first(where: { $0.id == identityKey }) { control(field) }
                        if let field = fields.first(where: { $0.id == "description" }) { control(field) }
                    }
                    Section {
                        DisclosureGroup("Advanced options", isExpanded: $advanced) {
                            ForEach(
                                fields.filter {
                                    ![
                                        "subnet", "ip_address", "prefix", "hostname", "hw_address", "duid", "client_id",
                                        "description",
                                    ].contains($0.id)
                                }
                            ) { control($0) }
                        }
                    }
                } else {
                    ForEach(groups, id: \.self) { group in
                        Section(group) {
                            ForEach(fields.filter { $0.group == group }) { field in
                                if workspace.canWrite {
                                    control(field)
                                } else if let value = values[field.id], !value.isEmpty {
                                    CopyValue(field.label, value: display(value, field: field))
                                } else if !isReservation {
                                    LabeledContent(field.label, value: "Default")
                                }
                            }
                        }
                    }
                }
                if input.recordID != nil, workspace.canWrite {
                    Section {
                        Button("Delete \(input.collection.singular.lowercased())", role: .destructive) {
                            confirmDelete = true
                        }
                    }
                }
            } else if !finished {
                Section {
                    if !workspace.isConnected {
                        ContentUnavailableView("Firewall disconnected", systemImage: "network.slash")
                    } else if busy {
                        ProgressView("Reading configuration")
                    } else {
                        Button("Load configuration") { Task { await load() } }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle(review && !finished ? "Review change" : input.collection.singular)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .interactiveDismissDisabled(busy || (!finished && workspace.canWrite && !patch.fields.isEmpty))
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button(finished || !workspace.canWrite ? "Done" : review ? "Edit" : "Cancel") {
                    if review && !finished { review = false } else { dismiss() }
                }
                .disabled(busy)
            }
            if busy && original != nil {
                ToolbarItem(placement: .principal) { ProgressView().accessibilityLabel("Checking configuration") }
            }
            if original != nil && !review && !finished && workspace.canWrite {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Review") {
                        focused = nil
                        Task { await startReview() }
                    }
                    .disabled(patch.fields.isEmpty || busy)
                }
            }
        }
        .task { await load() }
        .onChange(of: workspace.generation) { _, _ in dismiss() }
        .confirmationDialog("Delete this configuration?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete \(input.collection.singular.lowercased())", role: .destructive) { Task { await remove() } }
        } message: {
            Text("Deletion saves a configuration change. Apply Kea separately to load it.")
        }
    }

    @ViewBuilder private func control(_ field: KeaField) -> some View {
        let options = choices(for: field)
        let binding = Binding(get: { values[field.id, default: ""] }, set: { values[field.id] = $0 })
        switch field.kind {
        case .toggle:
            Toggle(
                field.label,
                isOn: Binding(get: { binding.wrappedValue == "1" }, set: { binding.wrappedValue = $0 ? "1" : "0" }))
        case .choice where !options.isEmpty:
            Picker(field.label, selection: binding) {
                if options[""] == nil && binding.wrappedValue.isEmpty { Text("Select").tag("") }
                ForEach(options.keys.sorted(), id: \.self) { key in
                    Text(optionLabel(key, options)).tag(key)
                }
            }
        case .multiple where !options.isEmpty:
            DisclosureGroup(field.label) {
                ForEach(options.keys.filter { !$0.isEmpty }.sorted(), id: \.self) { key in
                    Toggle(
                        optionLabel(key, options),
                        isOn: Binding(
                            get: {
                                binding.wrappedValue.split(separator: ",").contains(Substring(key))
                            },
                            set: { selected in
                                var keys = binding.wrappedValue.split(separator: ",").map(String.init)
                                if selected { keys.append(key) } else { keys.removeAll { $0 == key } }
                                binding.wrappedValue = keys.joined(separator: ",")
                            }))
                }
            }
        default:
            VStack(alignment: .leading, spacing: 5) {
                Text(field.label).font(.caption).foregroundStyle(.secondary)
                TextField(field.label, text: binding, axis: field.kind == .lines ? .vertical : .horizontal)
                    .focused($focused, equals: field.id)
                    .accessibilityIdentifier("kea." + field.id)
                    .labelsHidden().autocorrectionDisabled().textInputAutocapitalization(.never)
                    .lineLimit(field.kind == .lines ? 2...6 : 1...1)
                if field.kind == .editableList {
                    Text("Separate entries with commas.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func choices(for field: KeaField) -> [String: JSON] {
        let options = original?.dhcpValue(field.id).fields ?? [:]
        if isReservation, field.id == "subnet", options.isEmpty { return scopeOptions }
        return options
    }

    private func optionLabel(_ key: String, _ options: [String: JSON]) -> String {
        let display = options[key]?["value"].text ?? ""
        return display.isEmpty ? (key.isEmpty ? "Default" : key) : display
    }

    private func draftValue(_ field: KeaField) -> String {
        if isReservation && ["hw_address", alternate].contains(field.id) && field.id != identityKey { return "" }
        return normalized(values[field.id, default: ""], field)
    }

    private func normalized(_ value: String, _ field: KeaField) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if field.kind == .editableList {
            return trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: ",")
        }
        return trimmed
    }

    private func changed(_ field: KeaField) -> Bool {
        let value = draftValue(field)
        let previous = normalized(original?.dhcpValue(field.id).dhcpSelection ?? "", field)
        if field.kind == .multiple {
            return Set(value.split(separator: ",")) != Set(previous.split(separator: ","))
        }
        return value != previous
    }

    private func display(_ value: String, field: KeaField) -> String {
        if field.kind == .toggle { return value == "1" ? "On" : "Off" }
        guard !value.isEmpty else { return "Default" }
        let options = choices(for: field)
        if field.kind == .choice { return optionLabel(value, options) }
        if field.kind == .multiple || field.kind == .editableList {
            return value.split(separator: ",").map { optionLabel(String($0), options) }.joined(separator: ", ")
        }
        return value
    }

    private var reviewSection: some View {
        Group {
            if let seed = input.seed {
                Section("Client") {
                    LabeledContent("Device", value: seed.title)
                    LabeledContent("Current lease", value: seed.displayAddress).monospacedDigit()
                }
            }
            Section("Configuration changes") {
                ForEach(fields.filter(changed)) { field in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(field.label).font(.subheadline.weight(.semibold))
                        if input.recordID != nil || input.collection.singleton {
                            Text(display(original?.dhcpValue(field.id).dhcpSelection ?? "", field: field))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(display(draftValue(field), field: field))
                            .font(.system(.subheadline, design: .monospaced)).foregroundStyle(Color.bwPositive)
                    }
                }
            }
            Section {
                if input.seed != nil {
                    Label(
                        "The existing lease stays active. Verify the reservation after the client renews.",
                        systemImage: "clock")
                }
                Label(
                    "Saving persists configuration on \(workspace.profile.name).", systemImage: "server.rack")
                Button("Authenticate & save") { Task { await save() } }
                    .fontWeight(.semibold)
            }
        }
    }

    private var verification: some View {
        Section("Verification") {
            if let renewal {
                if !renewal.address.isEmpty { CopyValue("Reserved IP", value: renewal.address).monospacedDigit() }
                if !renewal.prefix.isEmpty { CopyValue("Reserved prefix", value: renewal.prefix).monospacedDigit() }
            }
            Label(
                readBack ? "Configuration read back" : "Write acknowledged",
                systemImage: readBack ? "checkmark.circle.fill" : "info.circle"
            )
            .foregroundStyle(readBack ? Color.bwPositive : Color.secondary)
            if let applied {
                Label(
                    "Apply acknowledged and runtime checked",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(Color.bwPositive)
                if renewal != nil {
                    Label(
                        renewalVerified ? "Renewal verified" : "Awaiting renewal",
                        systemImage: renewalVerified ? "checkmark.circle.fill" : "clock"
                    )
                    .foregroundStyle(renewalVerified ? Color.bwPositive : Color.secondary)
                    if !baselineAvailable {
                        Text("The pre-apply lease table was unavailable. Verify the client lease on the appliance.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if !renewalVerified {
                        Button("Check client renewal") { Task { await verifyRenewal(after: applied) } }
                    }
                }
            } else {
                if readBack {
                    Button("Review apply") { showApplyReview = true }
                } else {
                    Text("Reopen the configuration and verify the saved values before applying.")
                }
                Text("Applying reloads shared Kea configuration and can load other pending changes.").font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Apply shared Kea configuration?", isPresented: $showApplyReview, titleVisibility: .visible)
        {
            Button("Apply Kea") { Task { await apply() } }
        }
    }

    @State private var showApplyReview = false

    private func load() async {
        guard workspace.isConnected, !busy else { return }
        let current = workspace.generation
        generation = current
        busy = true
        defer { busy = false }
        do {
            let object = try await readRecord()
            var draft = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, object.dhcpValue($0.id).dhcpSelection) })
            var scopes: [JSON] = []
            if isReservation, input.seed != nil || object["subnet"].fields.isEmpty {
                if input.seed != nil {
                    scopes = try await readGrid(.subnet)
                } else {
                    scopes = (try? await readGrid(.subnet)) ?? []
                }
                for scope in scopes {
                    let id = scope["uuid"].text
                    let title = [scope["description"].text, scope["subnet"].text].filter { !$0.isEmpty }.joined(
                        separator: " · ")
                    if !id.isEmpty && !title.isEmpty { scopeOptions[id] = ["value": .string(title)] }
                }
            }
            if let seed = input.seed {
                let prefills = try KeaReservation.prefill(seed, subnets: scopes)
                if input.recordID == nil {
                    draft.merge(prefills) { _, new in new }
                } else {
                    guard KeaReservation.matchesClient(object, lease: seed), draft["subnet"] == prefills["subnet"]
                    else { throw DHCPFailure.changed }
                }
            }
            if isReservation {
                useHardware =
                    !draft["hw_address", default: ""].isEmpty
                    || (draft[alternate, default: ""].isEmpty && input.family == .v4)
            }
            guard current == workspace.generation else { return }
            original = object
            values = draft
            message = nil
        } catch {
            guard current == workspace.generation else { return }
            message = friendly(error)
        }
    }

    private func readGrid(_ collection: KeaCollection) async throws -> [JSON] {
        return try await KeaRead.grid(collection.endpoint("search", input.family), workspace: workspace)
    }

    private func readRecord(id: String? = nil) async throws -> JSON {
        let id = id ?? input.recordID
        let response = try await workspace.read(input.collection.endpoint("get", input.family, id: id))
        var object = response[input.collection.key(input.family)].dhcpSanitized
        guard !object.fields.isEmpty else { throw DHCPFailure.unreadable }
        let orderedFields = fields.filter { $0.kind == .editableList }
        if !orderedFields.isEmpty, let id {
            let records = try await readGrid(input.collection)
            guard let row = records.first(where: { $0["uuid"].text == id }) else { throw DHCPFailure.changed }
            for field in orderedFields {
                // Model GET returns a choice map. The grid retains the sequence submitted to Kea.
                if case .string = row[field.id] { object.setDHCPValue(row[field.id], at: field.id) }
            }
        }
        return object
    }

    private func checkReservation(_ draft: JSON) async throws {
        let scopes = try await readGrid(.subnet)
        let reservations = try await readGrid(.reservation)
        try KeaReservation.validate(
            draft, family: input.family, records: reservations, subnets: scopes, recordID: input.recordID)
        let current = try await readLeases()
        try KeaReservation.checkOccupancy(draft, leases: current, seed: input.seed)
    }

    private func startReview() async {
        guard !busy, workspace.canWrite, generation == workspace.generation else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            if isReservation { try await checkReservation(candidate) }
            guard generation == workspace.generation else { return }
            review = true
        } catch { message = friendly(error) }
    }

    private func readLeases() async throws -> [DeviceObservation] {
        let source: DeviceSource = input.family == .v4 ? .kea4 : .kea6
        return try await KeaRead.grid(source.path, workspace: workspace).compactMap {
            DeviceObservation($0, source: source)
        }
    }

    private func save() async {
        guard workspace.canWrite, !busy, generation == workspace.generation, let original else { return }
        let patch = patch
        let draft = candidate
        guard !patch.fields.isEmpty else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let action = input.collection.singleton || input.recordID != nil ? "set" : "add"
            let request = try await workspace.mutate(
                input.collection.endpoint(action, input.family, id: input.recordID),
                body: .object([input.collection.key(input.family): patch]),
                title: "Save Kea " + input.collection.singular.lowercased()
            ) {
                if !input.collection.singleton {
                    try await KeaRead.requireManaged(input.family, workspace: workspace)
                }
                if input.recordID != nil || input.collection.singleton {
                    let current = try await readRecord()
                    guard sameFields(current, original) else { throw DHCPFailure.changed }
                }
                if input.collection == .reservation { try await checkReservation(draft) }
            }
            guard request["result"].text == "saved" else {
                let prefix = input.collection.key(input.family) + "."
                let invalidFields = request["validations"].fields.keys.map { key in
                    key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : key
                }
                let labels = fields.filter { invalidFields.contains($0.id) }.map(\.label)
                if !labels.isEmpty {
                    throw DHCPFailure.invalid("Review the rejected fields: " + labels.joined(separator: ", ") + ".")
                }
                throw DHCPFailure.rejected
            }
            guard generation == workspace.generation else { return }
            let id = input.recordID ?? request["uuid"].text
            if input.collection.singleton || UUID(uuidString: id) != nil {
                do {
                    let stored = try await readRecord(id: input.collection.singleton ? nil : id)
                    readBack = fields.filter(changed).allSatisfy {
                        let storedValue = stored.dhcpValue($0.id).dhcpSelection
                        let expected = draft.dhcpValue($0.id).text
                        return $0.kind == .multiple
                            ? Set(storedValue.split(separator: ",")) == Set(expected.split(separator: ","))
                            : storedValue == expected
                    }
                } catch { readBack = false }
            }
            if !readBack { message = friendly(DHCPFailure.verification) }
            guard generation == workspace.generation else { return }
            if input.collection == .reservation {
                let target = KeaRenewal(family: input.family, reservation: draft, previous: nil)
                if !target.address.isEmpty || !target.prefix.isEmpty { renewal = target }
                if let seed = input.seed, target.matchesTarget(seed) { renewal?.previous = seed }
            }
            finished = true
            pending = true
            refreshed()
        } catch { if generation == workspace.generation { message = friendly(error) } }
    }

    private func sameFields(_ lhs: JSON, _ rhs: JSON) -> Bool {
        fields.allSatisfy { lhs.dhcpValue($0.id).dhcpSelection == rhs.dhcpValue($0.id).dhcpSelection }
    }

    private func remove() async {
        guard workspace.canWrite, !busy, let original, let recordID = input.recordID, generation == workspace.generation
        else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let result = try await workspace.mutate(
                input.collection.endpoint("del", input.family, id: recordID),
                title: "Delete Kea " + input.collection.singular.lowercased()
            ) {
                try await KeaRead.requireManaged(input.family, workspace: workspace)
                let current = try await readRecord()
                guard sameFields(current, original) else { throw DHCPFailure.changed }
            }
            guard result["result"].text == "deleted" else { throw DHCPFailure.rejected }
            do { readBack = try await !readGrid(input.collection).contains { $0["uuid"].text == recordID } } catch {
                readBack = false
            }
            if !readBack { message = friendly(DHCPFailure.verification) }
            guard generation == workspace.generation else { return }
            finished = true
            pending = true
            refreshed()
        } catch { if generation == workspace.generation { message = friendly(error) } }
    }

    private func apply() async {
        guard workspace.canWrite, !busy, applied == nil, generation == workspace.generation else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            if var target = renewal {
                if let before = try? await readLeases() {
                    baselineAvailable = true
                    if let prior = before.filter(target.matchesTarget).max(by: {
                        ($0.expiry ?? .distantPast) < ($1.expiry ?? .distantPast)
                    }) {
                        target.previous = prior
                    }
                    renewal = target
                } else {
                    baselineAvailable = false
                }
            }
            guard generation == workspace.generation else { return }
            let family = input.collection == .agent || input.collection == .ddns ? nil : input.family
            let agent = family == nil ? input.collection : nil
            applied = try await KeaRead.apply(workspace: workspace, family: family, agent: agent)
            refreshed()
        } catch DHCPFailure.runtime(let detail) {
            pending = false
            message = detail
        } catch { if generation == workspace.generation { message = friendly(error) } }
    }

    private func verifyRenewal(after applied: Date) async {
        guard !busy, let renewal, generation == workspace.generation else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let observations = try await readLeases()
            guard generation == workspace.generation else { return }
            renewalVerified = observations.contains { renewal.matches($0, after: applied) }
            if !renewalVerified { message = "No matching renewal has been observed yet." }
        } catch { if generation == workspace.generation { message = friendly(error) } }
    }
}

func friendly(_ error: any Error) -> String {
    (error as? DHCPFailure)?.errorDescription
        ?? "The appliance request did not complete. Refresh the current state before making another change."
}
