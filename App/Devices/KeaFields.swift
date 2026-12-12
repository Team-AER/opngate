import Foundation

struct KeaField: Identifiable {
    enum Kind { case text, lines, toggle, choice, multiple, editableList }
    let id: String
    let label: String
    let kind: Kind
    let group: String

    init(_ id: String, _ label: String, _ kind: Kind, _ group: String) {
        self.id = id
        self.label = label
        self.kind = kind
        self.group = group
    }
}

enum KeaFields {
    static let general4: [KeaField] = [
        .init("general.enabled", "Enabled", .toggle, "Service"),
        .init("general.manual_config", "Manual config", .toggle, "Service"),
        .init("general.interfaces", "Interfaces", .multiple, "General settings"),
        .init("general.service_sockets_max_retries", "Socket retries", .text, "General settings"),
        .init("general.service_sockets_retry_wait_time", "Socket retry wait time", .text, "General settings"),
        .init("general.valid_lifetime", "Valid lifetime", .text, "General settings"),
        .init("general.decline_probation_period", "Decline Probation Period", .text, "General settings"),
        .init("general.fwrules", "Firewall rules", .toggle, "General settings"),
        .init("general.dhcp_socket_type", "Socket Type", .choice, "General settings"),
        .init("general.compatibility", "Compatibility Options", .multiple, "General settings"),
        .init("lexpire.hold_reclaimed_time", "Affinity lifetime", .text, "Lease Expiration"),
        .init("lexpire.reclaim_timer_wait_time", "Reclamation delay", .text, "Lease Expiration"),
        .init("lexpire.flush_reclaimed_timer_wait_time", "Reclamation initiation", .text, "Lease Expiration"),
        .init("lexpire.max_reclaim_time", "Maximum Reclamation time", .text, "Lease Expiration"),
        .init("lexpire.max_reclaim_leases", "Maximum reclamation leases", .text, "Lease Expiration"),
        .init("lexpire.unwarned_reclaim_cycles", "Cleanup circles", .text, "Lease Expiration"),
        .init("ha.enabled", "Enabled", .toggle, "High Availability"),
        .init("ha.this_server_name", "This server name", .text, "High Availability"),
        .init("ha.max_unacked_clients", "Max Unacked clients", .text, "High Availability"),
    ]

    static let general6: [KeaField] = [
        .init("general.enabled", "Enabled", .toggle, "Service"),
        .init("general.manual_config", "Manual config", .toggle, "Service"),
        .init("general.interfaces", "Interfaces", .multiple, "General settings"),
        .init("general.service_sockets_max_retries", "Socket retries", .text, "General settings"),
        .init("general.service_sockets_retry_wait_time", "Socket retry wait time", .text, "General settings"),
        .init("general.valid_lifetime", "Valid lifetime", .text, "General settings"),
        .init("general.decline_probation_period", "Decline Probation Period", .text, "General settings"),
        .init("general.mac_sources", "MAC sources", .multiple, "General settings"),
        .init("general.fwrules", "Firewall rules", .toggle, "General settings"),
        .init("lexpire.hold_reclaimed_time", "Affinity lifetime", .text, "Lease Expiration"),
        .init("lexpire.reclaim_timer_wait_time", "Reclamation delay", .text, "Lease Expiration"),
        .init("lexpire.flush_reclaimed_timer_wait_time", "Reclamation initiation", .text, "Lease Expiration"),
        .init("lexpire.max_reclaim_time", "Maximum Reclamation time", .text, "Lease Expiration"),
        .init("lexpire.max_reclaim_leases", "Maximum reclamation leases", .text, "Lease Expiration"),
        .init("lexpire.unwarned_reclaim_cycles", "Cleanup circles", .text, "Lease Expiration"),
        .init("ha.enabled", "Enabled", .toggle, "High Availability"),
        .init("ha.this_server_name", "This server name", .text, "High Availability"),
        .init("ha.max_unacked_clients", "Max Unacked clients", .text, "High Availability"),
    ]

    static let subnet4: [KeaField] = [
        .init("interface", "Interface", .choice, "Shared Networks"),
        .init("match_code", "Match Code", .choice, "Shared Networks"),
        .init("match_encoding", "Match Encoding", .choice, "Shared Networks"),
        .init("match_data", "Match Data", .text, "Shared Networks"),
        .init("subnet_id", "Subnet ID", .text, "Subnet"),
        .init("subnet", "Subnet", .text, "Subnet"),
        .init("description", "Description", .text, "Subnet"),
        .init("allocator", "Allocator", .choice, "Subnet"),
        .init("pools", "Pools", .lines, "Subnet"),
        .init("valid_lifetime", "Valid lifetime", .text, "Subnet"),
        .init("match-client-id", "Match client-id", .toggle, "Subnet"),
        .init("ping_check", "ICMP ping", .toggle, "Subnet"),
        .init("option_data_autocollect", "Auto collect option data", .toggle, "DHCP options"),
        .init("option_data.routers", "Routers (gateway)", .editableList, "DHCP options"),
        .init("option_data.domain_name_servers", "DNS servers", .editableList, "DHCP options"),
        .init("option_data.domain_name", "Domain name", .text, "DHCP options"),
        .init("option_data.ntp_servers", "NTP servers", .editableList, "DHCP options"),
        .init("option_data.static_routes", "Static routes", .text, "DHCP options"),
        .init("option_data.classless_static_route", "Classless static routes", .text, "DHCP options"),
        .init("option_data.domain_search", "Domain search", .editableList, "DHCP options"),
        .init("option_data.time_servers", "Time servers", .editableList, "DHCP options"),
        .init("option_data.tftp_server_name", "TFTP server", .text, "DHCP options"),
        .init("option_data.boot_file_name", "TFTP bootfile name", .text, "DHCP options"),
        .init("option_data.v6_only_preferred", "IPv6-only Preferred (Option 108)", .text, "DHCP options"),
        .init("option_data.v4_dnr", "DNR option content", .text, "DHCP options"),
        .init("option", "Options", .multiple, "DHCP options"),
        .init("next_server", "Next server", .text, "Boot settings"),
        .init("server_hostname", "Server hostname", .text, "Boot settings"),
        .init("boot_file_name", "Boot filename", .text, "Boot settings"),
        .init("ddns_forward_zone", "DNS forward zone", .text, "Dynamic DNS"),
        .init("ddns_reverse_zone", "DNS reverse zone", .text, "Dynamic DNS"),
        .init("ddns_qualifying_suffix", "DNS qualifying suffix", .text, "Dynamic DNS"),
        .init("ddns_dns_server", "DNS server address", .text, "Dynamic DNS"),
        .init("ddns_dns_port", "DNS server port", .text, "Dynamic DNS"),
        .init("ddns_domain_key_name", "TSIG key name", .text, "Dynamic DNS"),
        .init("ddns_domain_key_algorithm", "TSIG algorithm", .choice, "Dynamic DNS"),
        .init("ddns_override_no_update", "Override no update", .toggle, "Dynamic DNS"),
        .init("ddns_override_client_update", "Override client update", .toggle, "Dynamic DNS"),
        .init("ddns_update_on_renew", "Update on renew", .toggle, "Dynamic DNS"),
        .init("ddns_conflict_resolution_mode", "Conflict resolution mode", .choice, "Dynamic DNS"),
    ]

    static let subnet6: [KeaField] = [
        .init("subnet_id", "Subnet ID", .text, "Details"),
        .init("interface", "Interface", .choice, "Details"),
        .init("dynamic_prefix", "Dynamic Prefix", .toggle, "Details"),
        .init("subnet", "Subnet", .text, "Details"),
        .init("allocator", "Allocator", .choice, "Details"),
        .init("pd-allocator", "PD Allocator", .choice, "Details"),
        .init("pools", "Pools", .lines, "Details"),
        .init("valid_lifetime", "Valid lifetime", .text, "Details"),
        .init("description", "Description", .text, "Details"),
        .init("option_data_autocollect", "Auto collect option data", .toggle, "DHCP options"),
        .init("option_data.dns_servers", "DNS servers", .editableList, "DHCP options"),
        .init("option_data.domain_search", "Domain search", .editableList, "DHCP options"),
        .init("option_data.v6_dnr", "DNR option content", .text, "DHCP options"),
        .init("option", "Options", .multiple, "DHCP options"),
        .init("ddns_forward_zone", "DNS forward zone", .text, "Dynamic DNS"),
        .init("ddns_reverse_zone", "DNS reverse zone", .text, "Dynamic DNS"),
        .init("ddns_qualifying_suffix", "DNS qualifying suffix", .text, "Dynamic DNS"),
        .init("ddns_dns_server", "DNS server address", .text, "Dynamic DNS"),
        .init("ddns_dns_port", "DNS server port", .text, "Dynamic DNS"),
        .init("ddns_domain_key_name", "TSIG key name", .text, "Dynamic DNS"),
        .init("ddns_domain_key_algorithm", "TSIG key algorithm", .choice, "Dynamic DNS"),
        .init("ddns_override_no_update", "Override no update", .toggle, "Dynamic DNS"),
        .init("ddns_override_client_update", "Override client update", .toggle, "Dynamic DNS"),
        .init("ddns_update_on_renew", "Update on renew", .toggle, "Dynamic DNS"),
        .init("ddns_conflict_resolution_mode", "Conflict resolution mode", .choice, "Dynamic DNS"),
    ]

    static let reservation4: [KeaField] = [
        .init("subnet", "Subnet", .choice, "Client identity"),
        .init("ip_address", "IP address", .text, "Client identity"),
        .init("hw_address", "MAC address", .text, "Client identity"),
        .init("client_id", "Client ID", .text, "Client identity"),
        .init("hostname", "Hostname", .text, "Client identity"),
        .init("description", "Description", .text, "Client identity"),
        .init("option_data.routers", "Routers (gateway)", .editableList, "DHCP option data"),
        .init("option_data.static_routes", "Static routes", .text, "DHCP option data"),
        .init("option_data.classless_static_route", "Classless static routes", .text, "DHCP option data"),
        .init("option_data.domain_name_servers", "DNS servers", .editableList, "DHCP option data"),
        .init("option_data.domain_name", "Domain name", .text, "DHCP option data"),
        .init("option_data.domain_search", "Domain search", .editableList, "DHCP option data"),
        .init("option_data.ntp_servers", "NTP servers", .editableList, "DHCP option data"),
        .init("option_data.time_servers", "Time servers", .editableList, "DHCP option data"),
        .init("option_data.tftp_server_name", "TFTP server", .text, "DHCP option data"),
        .init("option_data.boot_file_name", "TFTP bootfile name", .text, "DHCP option data"),
        .init("option", "Options", .multiple, "DHCP option data"),
        .init("next_server", "Next server", .text, "Boot settings"),
        .init("server_hostname", "Server hostname", .text, "Boot settings"),
        .init("boot_file_name", "Boot filename", .text, "Boot settings"),
    ]

    static let reservation6: [KeaField] = [
        .init("subnet", "Subnet", .choice, "Client identity"),
        .init("ip_address", "IP address", .text, "Client identity"),
        .init("prefix", "Prefix", .text, "Client identity"),
        .init("duid", "DUID", .text, "Client identity"),
        .init("hw_address", "MAC address", .text, "Client identity"),
        .init("hostname", "Hostname", .text, "Client identity"),
        .init("domain_search", "Domain search", .editableList, "Client identity"),
        .init("option", "Options", .multiple, "Client identity"),
        .init("description", "Description", .text, "Client identity"),
    ]

    static let option4: [KeaField] = [
        .init("description", "Description", .text, "Details"),
        .init("match_code", "Match Code", .choice, "Match DHCP option"),
        .init("match_encoding", "Match Encoding", .choice, "Match DHCP option"),
        .init("match_data", "Match Data", .text, "Match DHCP option"),
        .init("code", "Set Code", .choice, "Set DHCP option"),
        .init("encoding", "Set Encoding", .choice, "Set DHCP option"),
        .init("data", "Set Data", .text, "Set DHCP option"),
        .init("force", "Force", .toggle, "Set DHCP option"),
    ]

    static let option6: [KeaField] = [
        .init("description", "Description", .text, "Details"),
        .init("match_code", "Match Code", .choice, "Match DHCP option"),
        .init("match_encoding", "Match Encoding", .choice, "Match DHCP option"),
        .init("match_data", "Match Data", .text, "Match DHCP option"),
        .init("code", "Set Code", .choice, "Set DHCP option"),
        .init("encoding", "Set Encoding", .choice, "Set DHCP option"),
        .init("data", "Set Data", .text, "Set DHCP option"),
        .init("force", "Force", .toggle, "Set DHCP option"),
    ]

    static let peer: [KeaField] = [
        .init("name", "Name", .text, "Details"),
        .init("role", "Role", .choice, "Details"),
        .init("url", "Url", .text, "Details"),
    ]

    static let pdPool: [KeaField] = [
        .init("subnet", "Subnet", .choice, "Details"),
        .init("prefix", "Prefix", .text, "Details"),
        .init("prefix_len", "Prefix length", .text, "Details"),
        .init("delegated_len", "Delegated Length", .text, "Details"),
        .init("description", "Description", .text, "Details"),
    ]

    static let agent: [KeaField] = [
        .init("general.enabled", "Enabled", .toggle, "General"),
        .init("general.http_host", "Bind address", .text, "General"),
        .init("general.http_port", "Bind port", .text, "General"),
    ]

    static let ddns: [KeaField] = [
        .init("general.enabled", "Enabled", .toggle, "Service"),
        .init("general.manual_config", "Manual config", .toggle, "Service"),
        .init("general.server_ip", "Bind address", .text, "General settings"),
        .init("general.server_port", "Bind port", .text, "General settings"),
    ]

}
