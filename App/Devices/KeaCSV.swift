import OpnGateKit
import SwiftUI
import UniformTypeIdentifiers

struct KeaCSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText, .plainText]
    var contents: String

    init(contents: String) { self.contents = contents }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let contents = String(data: data, encoding: .utf8)
        else {
            throw DHCPFailure.invalid("Choose a UTF-8 CSV file.")
        }
        self.contents = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(contents.utf8))
    }
}

enum KeaCSV {
    static func fields(_ family: DHCPFamily) -> [String] {
        KeaCollection.reservation.fields(family).map(\.id)
    }

    static func export(_ rows: [JSON], columns: [String]) -> String {
        let lines =
            [columns]
            + rows.map { row in
                columns.map { column in
                    row[column] == .null ? row.dhcpValue(column).text : row[column].text
                }
            }
        return lines.map { line in
            line.map { value in
                if value.contains(";") || value.contains("\"") || value.contains(where: \.isNewline) {
                    return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return value
            }.joined(separator: ";")
        }.joined(separator: "\n") + "\n"
    }

    static func read(_ text: String, family: DHCPFamily, scopes: [JSON], existing: [JSON]) throws -> (
        columns: [String], records: [JSON]
    ) {
        let lines = try parse(text)
        guard let header = lines.first, !header.isEmpty, lines.count > 1 else {
            throw DHCPFailure.invalid("The CSV must have a header and at least one reservation.")
        }
        let columns = header.enumerated().map {
            $0.offset == 0 ? $0.element.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")) : $0.element
        }
        guard Set(columns).count == columns.count, Set(columns).isSubset(of: Set(fields(family))) else {
            throw DHCPFailure.invalid("The CSV contains unknown or duplicate columns.")
        }
        var accepted: [JSON] = []
        for (index, line) in lines.dropFirst().enumerated() {
            guard line.count == columns.count else {
                throw DHCPFailure.invalid("CSV row \(index + 2) does not have the expected number of columns.")
            }
            var row = JSON.object(Dictionary(uniqueKeysWithValues: zip(columns, line.map(JSON.string))))
            let address = row["ip_address"].text
            if let parsed = DHCPAddress(address) {
                let matches = scopes.filter { parsed.belongs(to: $0["subnet"].text) }
                guard matches.count <= 1 else {
                    throw DHCPFailure.invalid("CSV row \(index + 2) matches overlapping subnets.")
                }
                if let found = matches.first {
                    guard row["subnet"].text.isEmpty || row["subnet"].text == found["uuid"].text else {
                        throw DHCPFailure.invalid("CSV row \(index + 2) names a different subnet from its address.")
                    }
                    row["subnet"] = found["uuid"]
                }
            }
            do {
                try KeaReservation.validate(
                    row, family: family, records: existing + accepted, subnets: scopes, recordID: nil)
                let key = family == .v4 ? "hw_address" : "duid"
                guard !row[key].text.isEmpty else {
                    throw DHCPFailure.invalid(
                        "This CSV import requires a \(family == .v4 ? "MAC address" : "DUID") to protect existing records."
                    )
                }
            } catch {
                throw DHCPFailure.invalid("CSV row \(index + 2). " + friendly(error))
            }
            accepted.append(row)
        }
        return (columns.contains("subnet") ? columns : columns + ["subnet"], accepted)
    }

    private static func parse(_ text: String) throws -> [[String]] {
        let firstLine = text.prefix { !$0.isNewline }
        let delimiter: Character = firstLine.contains(";") ? ";" : ","
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var closed = false
        var iterator = text.makeIterator()
        var next = iterator.next()
        while let character = next {
            next = iterator.next()
            if quoted {
                if character == "\"" {
                    if next == "\"" {
                        field.append("\"")
                        next = iterator.next()
                    } else {
                        quoted = false
                        closed = true
                    }
                } else {
                    field.append(character)
                }
            } else if character == delimiter || character.isNewline {
                row.append(field)
                field = ""
                closed = false
                if character.isNewline {
                    if row.contains(where: { !$0.isEmpty }) || row.count > 1 { rows.append(row) }
                    row = []
                }
            } else if !closed && field.isEmpty && character == "\"" {
                quoted = true
            } else if !closed && character != "\"" {
                field.append(character)
            } else {
                throw DHCPFailure.invalid("The CSV contains an invalid quote.")
            }
        }
        guard !quoted else { throw DHCPFailure.invalid("The CSV contains an unclosed quote.") }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}

struct KeaCSVImport: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let family: DHCPFamily
    let contents: String
    var refreshed: () -> Void
    @State private var records: [JSON] = []
    @State private var message: String?
    @State private var saved = false
    @State private var busy = false
    @State private var previewed = false
    @State private var generation: UUID?

    var body: some View {
        List {
            if let message { Section { Label(message, systemImage: "info.circle") } }
            if !records.isEmpty {
                Section("New reservations · \(records.count)") {
                    ForEach(Array(records.enumerated()), id: \.offset) { _, row in
                        LabeledContent(
                            KeaCollection.reservation.mainLabel(row),
                            value: row["ip_address"].text.isEmpty ? row["prefix"].text : row["ip_address"].text)
                    }
                }
                if !saved && workspace.canWrite {
                    Button("Authenticate & import") { Task { await save() } }
                        .fontWeight(.semibold)
                }
            } else if !previewed {
                ProgressView("Checking for conflicts")
            }
        }
        .scrollContentBackground(.hidden).background(ThemeFill.canvas)
        .navigationTitle("Review CSV import")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(saved ? "Done" : "Cancel") { dismiss() }.disabled(busy)
            }
        }
        .task { await preview() }
        .onChange(of: workspace.generation) { _, _ in dismiss() }
    }

    private func input() async throws -> (columns: [String], records: [JSON]) {
        let scopes = try await KeaRead.grid(KeaCollection.subnet.endpoint("search", family), workspace: workspace)
        let existing = try await KeaRead.grid(
            KeaCollection.reservation.endpoint("search", family), workspace: workspace)
        return try KeaCSV.read(contents, family: family, scopes: scopes, existing: existing)
    }

    private func preview() async {
        guard workspace.isConnected, workspace.canWrite else { return }
        generation = workspace.generation
        defer { previewed = true }
        do {
            let result = try await input()
            if generation == workspace.generation { records = result.records }
        } catch { if generation == workspace.generation { message = friendly(error) } }
    }

    private func save() async {
        guard workspace.canWrite, generation == workspace.generation, !busy, !saved else { return }
        busy = true
        defer { busy = false }
        do {
            let current = try await input()
            guard generation == workspace.generation, current.records == records else { throw DHCPFailure.changed }
            let payload = KeaCSV.export(records, columns: current.columns)
            let response = try await workspace.mutate(
                "kea/" + family.model + "/upload_reservations",
                body: ["payload": .string(payload)],
                title: "Import Kea reservations"
            ) {
                try await KeaRead.requireManaged(family, workspace: workspace)
                let fresh = try await input()
                guard fresh.records == records else { throw DHCPFailure.changed }
            }
            guard generation == workspace.generation else { return }
            guard let inserted = Int(response["inserted"].text) else { throw DHCPFailure.rejected }
            saved = true
            do {
                let stored = try await KeaRead.grid(
                    KeaCollection.reservation.endpoint("search", family), workspace: workspace)
                let matched = records.filter { proposed in
                    stored.contains { row in
                        current.columns.allSatisfy { column in
                            let expected = proposed[column].text
                            let actual = row[column].text
                            return actual == expected
                        }
                    }
                }.count
                message =
                    matched == records.count
                    ? "All reservations read back. Apply Kea from the overview."
                    : "\(matched) of \(records.count) reservations read back. Review the appliance results before applying."
            } catch {
                message = "The appliance reported \(inserted) inserts. Read-back did not complete."
            }
            guard generation == workspace.generation else { return }
            saved = true
            refreshed()
        } catch {
            if generation == workspace.generation {
                message = friendly(error)
                records = []
                refreshed()
            }
        }
    }
}
