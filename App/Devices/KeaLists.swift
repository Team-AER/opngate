import OpnGateKit
import SwiftUI
import UniformTypeIdentifiers

struct KeaLeasesView: View {
    @Environment(Workspace.self) private var workspace
    let source: DeviceSource
    @State private var rows: [DeviceObservation] = []
    @State private var query = ""
    @State private var network: String?
    @State private var state: String?
    @State private var reserved: Bool?
    @State private var busy = false
    @State private var message: String?

    private var all: [DeviceObservation] { rows }
    private var visible: [DeviceObservation] {
        all.filter {
            (network == nil || $0.network == network) && (state == nil || $0.status == state)
                && (reserved == nil || reserved == $0.reserved)
                && DeviceGroup(primary: $0).matches(query)
        }
    }

    var body: some View {
        List {
            if let message { Section { Label(message, systemImage: "info.circle") } }
            Section {
                if !workspace.isConnected {
                    ContentUnavailableView("Firewall disconnected", systemImage: "network.slash")
                } else if busy {
                    ProgressView("Reading leases")
                } else if visible.isEmpty {
                    ContentUnavailableView("No matching leases", systemImage: "clock")
                }
                ForEach(visible) { row in
                    NavigationLink {
                        DeviceDetailView(group: DeviceGroup(primary: row), changed: refresh)
                    } label: {
                        DeviceRow(record: row)
                    }
                }
            } header: {
                HStack {
                    Text("Hostname / address")
                    Spacer()
                    Text("\(visible.count) shown").monospacedDigit()
                }
            } footer: {
                Text(source.rawValue + " · " + "\(all.filter { $0.status == "Active" }.count) active")
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle("Leases")
        .searchable(text: $query, prompt: "Hostname, address or identifier")
        .refreshable { await load() }
        .task(id: workspace.generation) {
            rows = []
            await load()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Network", selection: $network) {
                        Text("All networks").tag(String?.none)
                        ForEach(Set(all.map(\.network).filter { !$0.isEmpty }).sorted(), id: \.self) {
                            Text($0).tag(Optional($0))
                        }
                    }
                    Picker("Lease state", selection: $state) {
                        Text("All states").tag(String?.none)
                        ForEach(Set(all.map(\.status)).sorted(), id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Picker("Lease assignment", selection: $reserved) {
                        Text("All assignments").tag(Bool?.none)
                        Text("Reserved").tag(Optional(true))
                        Text("Dynamic").tag(Optional(false))
                    }
                    Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                } label: {
                    Label("Filter leases", systemImage: "line.3.horizontal.decrease")
                }
            }
        }
    }

    private func refresh() { Task { await load() } }

    private func load() async {
        guard !busy, workspace.isConnected else { return }
        let generation = workspace.generation
        busy = true
        defer { busy = false }
        do {
            let result = try await KeaRead.grid(source.path, workspace: workspace)
            guard generation == workspace.generation else { return }
            rows = result.compactMap { DeviceObservation($0, source: source) }
            message = nil
        } catch {
            if generation == workspace.generation { message = friendly(error) }
        }
    }
}

struct KeaCollectionView: View {
    @Environment(Workspace.self) private var workspace
    let family: DHCPFamily
    let collection: KeaCollection
    var refreshed: () -> Void = {}
    @State private var rows: [KeaRecord] = []
    @State private var query = ""
    @State private var message: String?
    @State private var busy = false
    @State private var editor: KeaEditorInput?
    @State private var importing = false
    @State private var exporting = false
    @State private var csv: CSVSelection?
    private struct CSVSelection: Identifiable {
        let id = UUID()
        let contents: String
    }

    var body: some View {
        List {
            if let message { Section { Label(message, systemImage: "info.circle") } }
            Section(family.rawValue) {
                if !workspace.isConnected {
                    ContentUnavailableView("Firewall disconnected", systemImage: "network.slash")
                } else if busy && rows.isEmpty {
                    ProgressView("Reading configuration")
                } else if rows.isEmpty {
                    ContentUnavailableView("No \(collection.title.lowercased())", systemImage: "tray")
                }
                ForEach(rows.filter(matches)) { record in
                    Button {
                        editor = .init(family: family, collection: collection, recordID: record.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(collection.mainLabel(record.values)).foregroundStyle(.primary).font(
                                    .subheadline.weight(.semibold))
                                if !collection.secondaryLabel(record.values).isEmpty {
                                    Text(collection.secondaryLabel(record.values)).font(
                                        .system(.caption, design: .monospaced)
                                    )
                                    .foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(
                                .secondary)
                        }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle(collection.title)
        .searchable(text: $query)
        .task(id: workspace.generation) {
            editor = nil
            rows = []
            await load()
        }
        .refreshable { await load() }
        .sheet(item: $editor) { input in
            NavigationStack { KeaEditor(input: input, refreshed: didChange) }
        }
        .sheet(item: $csv) { file in
            NavigationStack { KeaCSVImport(family: family, contents: file.contents, refreshed: didChange) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            do {
                let url = try result.get()
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 1_048_576 else {
                    throw DHCPFailure.invalid("Choose a UTF-8 CSV file up to 1 MB.")
                }
                csv = CSVSelection(contents: try String(contentsOf: url, encoding: .utf8))
            } catch { message = "The CSV file could not be opened. Choose a UTF-8 CSV file up to 1 MB." }
        }
        .fileExporter(
            isPresented: $exporting,
            document: KeaCSVDocument(
                contents: KeaCSV.export(rows.map(\.values), columns: KeaCSV.fields(family))),
            contentType: .commaSeparatedText, defaultFilename: "kea-reservations-v" + family.suffix
        ) { result in
            if case .failure = result { message = "The reservation export could not be saved." }
        }
        .toolbar {
            if collection == .reservation {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if workspace.canWrite {
                            Button("Import CSV", systemImage: "square.and.arrow.down") { importing = true }
                        }
                        Button("Export CSV", systemImage: "square.and.arrow.up") { exporting = true }
                            .disabled(rows.isEmpty)
                    } label: {
                        Label("Reservation CSV", systemImage: "ellipsis.circle")
                    }
                }
            }
            if workspace.canWrite {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add \(collection.singular.lowercased())", systemImage: "plus") {
                        editor = .init(family: family, collection: collection)
                    }
                }
            }
        }
    }

    private func matches(_ record: KeaRecord) -> Bool {
        query.isEmpty || collection.mainLabel(record.values).localizedCaseInsensitiveContains(query)
            || collection.secondaryLabel(record.values).localizedCaseInsensitiveContains(query)
    }

    private func didChange() {
        refreshed()
        Task { await load() }
    }

    private func load() async {
        guard !busy, workspace.isConnected else { return }
        let generation = workspace.generation
        busy = true
        defer { busy = false }
        do {
            let records = try await KeaRead.grid(collection.endpoint("search", family), workspace: workspace)
            guard generation == workspace.generation else { return }
            rows = records.compactMap(KeaRecord.init)
            message = nil
        } catch {
            if generation == workspace.generation { message = friendly(error) }
        }
    }
}

struct KeaLogsView: View {
    @Environment(Workspace.self) private var workspace
    @State private var query: String
    @State private var events: [JSON] = []
    @State private var message: String?

    init(search: String = "") { _query = State(initialValue: search) }

    var body: some View {
        List {
            if let message { Text(message).foregroundStyle(.secondary) }
            if !workspace.isConnected {
                ContentUnavailableView("Firewall disconnected", systemImage: "network.slash")
            } else if displayed.isEmpty {
                ContentUnavailableView("No matching log entries", systemImage: "text.alignleft")
            }
            ForEach(Array(displayed.enumerated()), id: \.offset) { _, event in
                VStack(alignment: .leading, spacing: 5) {
                    Text(event["message"].text).font(.subheadline).textSelection(.enabled)
                    Text(
                        [event["timestamp"].text, event["process_name"].text, event["severity"].text]
                            .filter { !$0.isEmpty }.joined(separator: " · ")
                    )
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.padding(.vertical, 3)
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle("Kea log")
        .searchable(text: $query, prompt: "Search recent entries")
        .onSubmit(of: .search) { Task { await load() } }
        .refreshable { await load() }
        .task(id: workspace.generation) {
            events = []
            await load()
        }
    }

    private var displayed: [JSON] {
        events.filter { query.isEmpty || $0["message"].text.localizedCaseInsensitiveContains(query) }
    }

    private func load() async {
        guard workspace.isConnected else { return }
        let generation = workspace.generation
        do {
            let result = try await workspace.read(
                "diagnostics/log/core/kea", body: ["rowCount": 100, "current": 1, "searchPhrase": .string(query)])
            guard generation == workspace.generation else { return }
            events = try checkedDHCPRows(result)
            message = nil
        } catch { if generation == workspace.generation { message = friendly(error) } }
    }
}
