# opngate GUI implementation inventory

Generated from the 26.7.11 catalog and Swift routing tables. These counts measure routing coverage. A management action requires device authentication and appliance permissions. Run `Scripts/coverage.sh` after changing routes.

1 History · 10 Web admin · 12 Legacy read · 2 Power · 29 Custom · 3 External help · 5 Metadata · 51 Read · 59 Editor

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
| Firewall | Aliases | Editor | /ui/firewall/alias |
| Firewall | Categories | Editor | /ui/firewall/category |
| Firewall › Diagnostics | Aliases | Custom | /ui/firewall/alias_util/ |
| Firewall › Diagnostics | Sessions | Read | /ui/diagnostics/firewall/pf_top |
| Firewall › Diagnostics | States | Read | /ui/diagnostics/firewall/states |
| Firewall › Diagnostics | Statistics | Custom | /ui/diagnostics/firewall/statistics |
| Firewall | Groups | Editor | /ui/firewall/group |
| Firewall › Log Files | General | Read | /ui/diagnostics/log/core/firewall |
| Firewall › Log Files | Live View | Custom | /ui/diagnostics/firewall/log |
| Firewall › Log Files | Overview | Read | /ui/diagnostics/firewall/stats |
| Firewall › Log Files | Plain View | Read | /ui/diagnostics/log/core/filter |
| Firewall › NAT | Destination NAT | Editor | /ui/firewall/d_nat |
| Firewall › NAT | NPTv6 | Editor | /ui/firewall/npt |
| Firewall › NAT | One-to-One NAT | Editor | /ui/firewall/one_to_one |
| Firewall › NAT | Source NAT | Editor | /ui/firewall/source_nat |
| Firewall | Rules | Editor | /ui/firewall/filter |
| Firewall › Settings | Advanced | Legacy read | /system_advanced_firewall.php |
| Firewall › Settings | Normalization | Legacy read | /firewall_scrub.php |
| Firewall › Settings | Schedules | Legacy read | /firewall_schedule.php |
| Firewall › Shaper | Pipes | Editor | /ui/trafficshaper#pipes |
| Firewall › Shaper | Queues | Editor | /ui/trafficshaper#queues |
| Firewall › Shaper | Rules | Editor | /ui/trafficshaper#rules |
| Firewall › Shaper | Status | Read | /ui/trafficshaper/service/statistics |
| Help | Commercial Support | External help | https://opnsense.org/support-overview/commercial-support/ |
| Help | Documentation | External help | https://docs.opnsense.org/ |
| Help | User Forum | External help | https://forum.opnsense.org/ |
| Interfaces | Assignments | Read | /ui/interfaces/assignment |
| Interfaces › Devices | Bridge | Editor | /ui/interfaces/bridge |
| Interfaces › Devices | GIF | Editor | /ui/interfaces/gif |
| Interfaces › Devices | GRE | Editor | /ui/interfaces/gre |
| Interfaces › Devices | LAGG | Editor | /ui/interfaces/lagg |
| Interfaces › Devices | Loopback | Editor | /ui/interfaces/loopback |
| Interfaces › Devices | Point-to-Point | Legacy read | /interfaces_ppps.php |
| Interfaces › Devices | TAP | Editor | /ui/interfaces/tap |
| Interfaces › Devices | VLAN | Editor | /ui/interfaces/vlan |
| Interfaces › Devices | VXLAN | Editor | /ui/interfaces/vxlan |
| Interfaces › Diagnostics | ARP Table | Read | /ui/diagnostics/interface/arp |
| Interfaces › Diagnostics | DNS Lookup | Web admin | /ui/diagnostics/dns_diagnostics |
| Interfaces › Diagnostics | NDP Table | Read | /ui/diagnostics/interface/ndp |
| Interfaces › Diagnostics | Netstat | Custom | /ui/diagnostics/interface/netstat |
| Interfaces › Diagnostics | Packet Capture | Metadata | /ui/diagnostics/packet_capture |
| Interfaces › Diagnostics | Ping | Web admin | /ui/diagnostics/ping |
| Interfaces › Diagnostics | Port Probe | Web admin | /ui/diagnostics/portprobe |
| Interfaces › Diagnostics | Trace Route | Web admin | /ui/diagnostics/traceroute |
| Interfaces › Hostwatch | Hosts | Read | /ui/hostdiscovery/settings#hosts |
| Interfaces › Hostwatch | Log File | Read | /ui/diagnostics/log/core/hostwatch |
| Interfaces › Hostwatch | Settings | Editor | /ui/hostdiscovery/settings#settings |
| Interfaces | Neighbors | Editor | /ui/interfaces/neighbor |
| Interfaces | Overview | Read | /ui/interfaces/overview |
| Interfaces | Settings | Editor | /ui/interfaces/settings |
| Interfaces › Virtual IPs | Settings | Editor | /ui/interfaces/vip |
| Interfaces › Virtual IPs | Status | Read | /ui/diagnostics/interface/vip |
| Interfaces › Wireless | Devices | Editor | /ui/interfaces/wireless |
| Lobby | Dashboard | Custom | /ui/core/dashboard |
| Lobby | License | Custom | /ui/core/license |
| Lobby | Logout | Custom | /index.php?logout |
| Lobby | Password | Web admin | /system_usermanager_passwordmg.php |
| Power | Power Off | Power | /ui/core/halt |
| Power | Reboot | Power | /ui/core/reboot |
| Reporting | Health | Custom | /ui/diagnostics/systemhealth |
| Reporting | Insight | Custom | /ui/diagnostics/networkinsight |
| Reporting | NetFlow | Custom | /ui/diagnostics/netflow |
| Reporting | Traffic | Custom | /ui/diagnostics/traffic |
| Reporting | Unbound DNS | Custom | /ui/unbound/overview |
| Services › Captive Portal | Administration | Editor | /ui/captiveportal |
| Services › Captive Portal | Log File | Read | /ui/diagnostics/log/core/portalauth |
| Services › Captive Portal | Sessions | Read | /ui/captiveportal/session |
| Services › Captive Portal | Vouchers | Metadata | /ui/captiveportal/voucher |
| Services › DHCRelay | Configuration | Editor | /ui/dhcrelay/relay |
| Services › DHCRelay | Log File | Read | /ui/diagnostics/log/core/dhcrelay |
| Services › Dnsmasq DNS & DHCP | DHCP boot | Editor | /ui/dnsmasq/settings#dhcpboot |
| Services › Dnsmasq DNS & DHCP | DHCP options | Editor | /ui/dnsmasq/settings#dhcpoptions |
| Services › Dnsmasq DNS & DHCP | DHCP ranges | Editor | /ui/dnsmasq/settings#dhcpranges |
| Services › Dnsmasq DNS & DHCP | DHCP tags | Editor | /ui/dnsmasq/settings#dhcptags |
| Services › Dnsmasq DNS & DHCP | Domains | Editor | /ui/dnsmasq/settings#domains |
| Services › Dnsmasq DNS & DHCP | General | Editor | /ui/dnsmasq/settings#general |
| Services › Dnsmasq DNS & DHCP | Hosts | Editor | /ui/dnsmasq/settings#hosts |
| Services › Dnsmasq DNS & DHCP | Leases | Custom | /ui/dnsmasq/leases |
| Services › Dnsmasq DNS & DHCP | Log File | Read | /ui/diagnostics/log/core/dnsmasq |
| Services › Intrusion Detection | Administration | Editor | /ui/ids |
| Services › Intrusion Detection | Log File | Read | /ui/diagnostics/log/core/suricata |
| Services › Intrusion Detection | Policy | Editor | /ui/ids/policy |
| Services › Kea DHCP | Control Agent | Custom | /ui/kea/dhcp/ctrl_agent |
| Services › Kea DHCP | DDNS Agent | Custom | /ui/kea/dhcp/ddns |
| Services › Kea DHCP | Kea DHCPv4 | Custom | /ui/kea/dhcp/v4 |
| Services › Kea DHCP | Kea DHCPv6 | Custom | /ui/kea/dhcp/v6 |
| Services › Kea DHCP | Leases DHCPv4 | Custom | /ui/kea/dhcp/leases4 |
| Services › Kea DHCP | Leases DHCPv6 | Custom | /ui/kea/dhcp/leases6 |
| Services › Kea DHCP | Log File | Read | /ui/diagnostics/log/core/kea |
| Services › Monit | Log File | Read | /ui/diagnostics/log/core/monit |
| Services › Monit | Settings | Editor | /ui/monit |
| Services › Monit | Status | Custom | /ui/monit/status |
| Services › Network Time | GPS | Legacy read | /services_ntpd_gps.php |
| Services › Network Time | General | Legacy read | /services_ntpd.php |
| Services › Network Time | Log File | Read | /ui/diagnostics/log/core/ntpd |
| Services › Network Time | PPS | Legacy read | /services_ntpd_pps.php |
| Services › Network Time | Status | Read | /ui/ntpd/status |
| Services | OpenDNS | Legacy read | /services_opendns.php |
| Services | Router Advertisements | Editor | /ui/radvd/settings |
| Services › Unbound DNS | Access Lists | Editor | /ui/unbound/acl |
| Services › Unbound DNS | Advanced | Editor | /ui/unbound/advanced |
| Services › Unbound DNS | Blocklists | Editor | /ui/unbound/dnsbl/index |
| Services › Unbound DNS | DNS over TLS | Editor | /ui/unbound/dot |
| Services › Unbound DNS | General | Editor | /ui/unbound/general |
| Services › Unbound DNS | Log File | Read | /ui/diagnostics/log/core/resolver |
| Services › Unbound DNS | Overrides | Editor | /ui/unbound/overrides |
| Services › Unbound DNS | Query Forwarding | Editor | /ui/unbound/forward |
| Services › Unbound DNS | Statistics | Read | /ui/unbound/stats |
| System › Access | Groups | Read | /ui/auth/group |
| System › Access | Privileges | Read | /ui/auth/priv |
| System › Access | Servers | Legacy read | /system_authservers.php |
| System › Access | Tester | Web admin | /diag_authentication.php |
| System › Access | Users | Read | /ui/auth/user |
| System › Configuration | Backups | History | /diag_backup.php |
| System › Configuration | Defaults | Web admin | /ui/core/defaults |
| System › Configuration | History | Custom | /ui/core/backup/history/this |
| System › Configuration | Wizard | Web admin | /ui/core/initial_setup |
| System › Diagnostics | Activity | Read | /ui/diagnostics/activity |
| System › Diagnostics | Services | Custom | /ui/core/service |
| System › Diagnostics | Statistics | Read | /ui/diagnostics/system/memory |
| System › Firmware | Changelog | Custom | /ui/core/firmware#changelog |
| System › Firmware | Log File | Read | /ui/diagnostics/log/core/pkg |
| System › Firmware | Packages | Custom | /ui/core/firmware#packages |
| System › Firmware | Plugins | Custom | /ui/core/firmware#plugins |
| System › Firmware | Reporter | Web admin | /crash_reporter.php |
| System › Firmware | Settings | Custom | /ui/core/firmware#settings |
| System › Firmware | Status | Custom | /ui/core/firmware#status |
| System › Firmware | Updates | Custom | /ui/core/firmware#updates |
| System › Gateways | Configuration | Editor | /ui/routing/configuration |
| System › Gateways | Group | Editor | /ui/routing/gateway_groups |
| System › Gateways | Log File | Read | /ui/diagnostics/log/core/gateways |
| System › High Availability | Settings | Read | /ui/core/hasync |
| System › High Availability | Status | Read | /ui/core/hasync_status |
| System › Log Files | Audit | Read | /ui/diagnostics/log/core/audit |
| System › Log Files | Backend | Read | /ui/diagnostics/log/core/configd |
| System › Log Files | Boot | Read | /ui/diagnostics/log/core/boot |
| System › Log Files | General | Read | /ui/diagnostics/log/core/system |
| System › Log Files | Web GUI | Read | /ui/diagnostics/log/core/lighttpd |
| System › Routes | Configuration | Editor | /ui/routes |
| System › Routes | Log File | Read | /ui/diagnostics/log/core/routing |
| System › Routes | Status | Read | /ui/diagnostics/interface/routes |
| System › Settings | Administration | Legacy read | /system_advanced_admin.php |
| System › Settings | Cron | Editor | /ui/cron |
| System › Settings | General | Legacy read | /system_general.php |
| System › Settings | Logging | Editor | /ui/syslog |
| System › Settings | Miscellaneous | Legacy read | /system_advanced_misc.php |
| System › Settings | Tunables | Editor | /ui/core/tunables |
| System | Snapshots | Custom | /ui/core/snapshots |
| System › Trust | Authorities | Read | /ui/trust/ca |
| System › Trust | Certificates | Read | /ui/trust/cert |
| System › Trust | Revocation | Read | /ui/trust/crl |
| System › Trust | Settings | Editor | /ui/trust/settings |
| VPN › IPsec | Connections | Editor | /ui/ipsec/connections |
| VPN › IPsec | Key Pairs | Metadata | /ui/ipsec/key_pairs |
| VPN › IPsec | Lease Status | Read | /ui/ipsec/leases |
| VPN › IPsec | Log File | Read | /ui/diagnostics/log/core/ipsec |
| VPN › IPsec | Mobile & Advanced Settings | Editor | /ui/ipsec/connections/settings |
| VPN › IPsec | Pre-Shared Keys | Metadata | /ui/ipsec/pre_shared_keys |
| VPN › IPsec | Security Association Database | Read | /ui/ipsec/sad |
| VPN › IPsec | Security Policy Database | Editor | /ui/ipsec/spd |
| VPN › IPsec | Status Overview | Read | /ui/ipsec/sessions |
| VPN › IPsec | Virtual Tunnel Interfaces | Editor | /ui/ipsec/vti |
| VPN › OpenVPN | Client Export | Metadata | /ui/openvpn/export |
| VPN › OpenVPN | Client Specific Overrides | Editor | /ui/openvpn/client_overwrites |
| VPN › OpenVPN | Connection Status | Read | /ui/openvpn/status |
| VPN › OpenVPN | Instances | Editor | /ui/openvpn/instances |
| VPN › OpenVPN | Log File | Read | /ui/diagnostics/log/core/openvpn |
| VPN › WireGuard | Instances | Editor | /ui/wireguard/general#instances |
| VPN › WireGuard | Log File | Read | /ui/diagnostics/log/core/wireguard |
| VPN › WireGuard | Peer generator | Web admin | /ui/wireguard/general#configbuilder |
| VPN › WireGuard | Peers | Editor | /ui/wireguard/general#peers |
| VPN › WireGuard | Status | Read | /ui/wireguard/diagnostics/ |

## Standard packages

The package inventory filters for standard tiers. Available actions depend on package state and privileges. The table counts available form mappings for each catalog entry.

| Package | Name | Mapped forms |
|---|---|---|
| os-debug | Debugging Tools | 0 / 0 |
| os-dec-hw | Deciso hardware | 0 / 0 |
| os-etpro-telemetry | ET Pro Telemetry | 0 / 0 |
| os-frr | FRRouting | 28 / 28 |
| os-git-backup | Git backup | 0 / 0 |
| os-isc-dhcp | ISC DHCP | 0 / 0 |
| os-q-feeds-connector | Q-Feeds | 1 / 1 |
| os-relayd | Relayd | 6 / 6 |
| os-sftp-backup | SFTP backup | 0 / 0 |
| os-stunnel | Stunnel | 2 / 2 |
| os-sunnyvalley | Sunny Valley repository | 0 / 0 |
| os-vmware | VMware tools | 0 / 0 |
