import Foundation

// Run with Scripts/coverage.sh from the project root.
@main
struct Coverage {
    static func main() throws {
        let catalog = try JSONDecoder().decode(
            JSON.self, from: Data(contentsOf: URL(fileURLWithPath: "App/Resources/AdminCatalog.json")))
        let routes = try String(contentsOfFile: "App/Administration/Catalog.swift", encoding: .utf8)
            .components(separatedBy: "struct AdminDestination: View").last!
            .components(separatedBy: "struct WebAdmin: View").first!
        let tables = try String(contentsOfFile: "App/Administration/Reports.swift", encoding: .utf8)
            .components(separatedBy: "static func forPage").first!
        let legacy = try String(contentsOfFile: "App/Administration/Legacy.swift", encoding: .utf8)
        let monitoring = try String(contentsOfFile: "App/Administration/Monitoring.swift", encoding: .utf8)
            .components(separatedBy: "enum RestrictedPage:")
        func mode(_ p: JSON) -> String {
            let id = p["id"].text
            if p["parts"].list.first?.text == "Power" { return "Power" }
            if legacy.contains("\"\(id)\"") { return "Legacy read" }
            if monitoring.first!.contains("\"\(id)\"") { return "Metadata" }
            if monitoring.last!.components(separatedBy: "var explanation").first!.contains("\"\(id)\"") {
                return "Web admin"
            }
            if id == "/diag_backup.php" { return "History" }
            if id.hasPrefix("https:") { return "External help" }
            if id.hasPrefix("/ui/diagnostics/log/core/") || tables.contains("\"\(id)\"") { return "Read" }
            if routes.contains("\"\(id)\"") || id.hasPrefix("/ui/core/firmware#") { return "Custom" }
            let models = p["forms"].list.compactMap { FormAPI.lookup($0.text) }
            if models.isEmpty { return "Web" }
            return models.contains(where: \.writable) ? "Editor" : "Read"
        }
        let pages = catalog["pages"].list
        let summary = Dictionary(grouping: pages, by: mode).map { "\($0.value.count) \($0.key)" }.sorted()
        print(
            """
            # opngate GUI implementation inventory

            Generated from the 26.7.11 catalog and Swift routing tables. These counts measure routing coverage. A management action requires device authentication and appliance permissions. Run `Scripts/coverage.sh` after changing routes.

            \(summary.joined(separator:" · "))

            - **Custom** opens a dedicated native workflow. Some workflows share one screen. For example, the traffic page opens the dashboard.
            - **Editor** has at least one writable mapped form. Some individual fields are read-only.
            - **Power** opens a reviewed reboot or shutdown workflow.
            - **Read** provides a native view of records or diagnostics.
            - **Legacy read** extracts selected fields from a fixed appliance page using the password session. Other settings need the web admin.
            - **Metadata** lists existing items or providers. Private keys, captures, voucher codes and exports are excluded from the display.
            - **History** opens existing backup revisions and comparisons. Local revisions support reviewed restore and deletion. Raw download requires web admin.
            - **Web admin** explains an active operation and links to related passive reports. The operation requires the web admin.
            - **External help** links to an OPNsense resource.

            The API mappings are source-derived. Counts do not imply a successful live response. See the verification notes for tested scope.

            | Section | Page | Route type | Path |
            |---|---|---|---|
            """)
        for p in pages {
            let parts = p["parts"].list.map(\.text)
            print(
                "| \(parts.dropLast().joined(separator:" › ")) | \(parts.last ?? "") | \(mode(p)) | \(p["id"].text) |")
        }
        print("\n## Standard packages\n")
        print(
            "The package inventory filters for standard tiers. Available actions depend on package state and privileges. The table counts available form mappings for each catalog entry.\n"
        )
        print("| Package | Name | Mapped forms |")
        print("|---|---|---|")
        for id in catalog["plugins"].fields.keys.sorted() {
            let plugin = catalog["plugins"][id]
            let forms = plugin["forms"].list
            print(
                "| \(id) | \(plugin["name"].text) | \(forms.compactMap { FormAPI.lookup($0.text) }.count) / \(forms.count) |"
            )
        }
    }
}
