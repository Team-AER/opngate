import Foundation
import OpnGateKit

/// Only controllers used by the installed app can opt into the read-only path.
/// OPNsense grids and metadata use POST even though they do not change state.
enum ReadPolicy {
    private static let resources = AdminCatalog.shared.forms.keys.compactMap(FormAPI.lookup)
    private static let grids = Set(resources.filter(\.collection).map(\.search))
        .union(StatusReport.grids.values).union(DeviceSource.allCases.map(\.path))
        .union(["core/service/search", "core/snapshots/search", "unbound/overview/search_queries"])
        .union(
            AdminCatalog.shared.pages.filter { $0.id.hasPrefix("/ui/diagnostics/log/core/") }.compactMap {
                StatusReport.forPage($0.id)?.path
            })
    private static let records = Set(resources.map { $0.route("get") })
    private static let reads = Set(StatusReport.gets.values).union([
        "firewall/alias_util/aliases", "core/backup/providers", "core/snapshots/is_supported",
        "diagnostics/firewall/log", "diagnostics/cpu_usage/getcputype",
        "diagnostics/firewall/pf_statistics/info", "diagnostics/firewall/pf_statistics/memory",
        "diagnostics/firewall/pf_statistics/timeouts", "diagnostics/firewall/pf_statistics/interfaces",
        "diagnostics/firewall/pf_statistics/rules", "monit/service/status", "monit/status/get/xml",
        "diagnostics/firewall/pf_states", "diagnostics/traffic/interface", "routes/gateway/status",
        "diagnostics/system/system_information", "diagnostics/system/system_time", "diagnostics/system/system_disk",
        "diagnostics/system/system_temperature", "diagnostics/system/system_resources",
        "kea/service/status", "kea/ddns/get", "kea/ctrl_agent/get",
        "diagnostics/systemhealth/get_rrd_list", "diagnostics/netflow/is_enabled", "diagnostics/netflow/status",
        "diagnostics/netflow/getconfig", "diagnostics/netflow/cache_stats",
        "unbound/overview/is_enabled", "unbound/overview/totals/10", "unbound/overview/rolling/1",
        "unbound/overview/rolling/24",
        "core/firmware/running", "core/firmware/get", "core/firmware/get_options", "core/firmware/info",
        "core/firmware/upgradestatus", "core/firmware/status",
    ])
    static func allows(_ path: String, body: JSON?) -> Bool {
        let parts = path.components(separatedBy: "/")
        guard parts.count >= 3, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
        if parts.count == 4 && path.hasPrefix("firewall/alias_util/list/") && AliasTables.valid(parts[3]) {
            return true
        }
        if let inventory = InventoryPage.allCases.first(where: { $0.path == path }) {
            if !inventory.paged { return body == nil }
            guard let body, let index = Int(body["current"].text), index > 0 else { return false }
            return body == grid(index, "")
        }
        if grids.contains(path) { return true }
        if let body {
            return body == .object([:])
                && (path == "core/firmware/log/0"
                    || (parts.count == 4 && parts[0] == "core" && parts[1] == "firmware"
                        && ["details", "license", "changelog"].contains(parts[2])))
        }
        if reads.contains(path) || records.contains(path) { return true }
        if parts[0] == "kea" && ["dhcpv4", "dhcpv6"].contains(parts[1]) {
            let allowed = [
                "get", "get_reservation", "get_option", "get_pd_pool", "get_subnet", "get_peer",
                "search_reservation", "search_option", "search_pd_pool", "search_subnet", "search_peer",
            ]
            return allowed.contains(parts[2])
                && (parts.count == 3 || (parts.count == 4 && UUID(uuidString: parts[3]) != nil))
        }
        if parts.count == 4 && (path.hasPrefix("core/backup/backups/") || path.hasPrefix("core/snapshots/get/")) {
            return true
        }
        if parts.count == 6 && path.hasPrefix("core/backup/diff/") { return true }
        if parts.count == 5 && path.hasPrefix("diagnostics/systemhealth/get_system_health/") { return true }
        if path.hasPrefix("diagnostics/networkinsight/timeserie/FlowInterfaceTotals/")
            || path.hasPrefix("diagnostics/networkinsight/top/FlowSourceAddrTotals/")
        {
            return true
        }
        return UUID(uuidString: parts.last ?? "") != nil && records.contains(parts.dropLast().joined(separator: "/"))
    }
}
