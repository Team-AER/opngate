# OPNGate operator storyboard

The examples use the offline Studio network. Management actions require a connected change-enabled profile. On iPhone start in the tab bar, on iPad use the matching sidebar item.

## Everyday tasks

| Goal | 1 · Find | 2 · Inspect | 3 · Act | 4 · Confirm |
| --- | --- | --- | --- | --- |
| Copy a client address | Devices → search atlas | Open atlas-nas | Tap the address, MAC or hostname | A checkmark replaces the copy icon. Paste the exact value locally. |
| Copy without leaving a list | Devices or DHCP leases | Hold a row | Choose address, MAC, hostname or client ID | The list keeps its filters. |
| Find the next lease to expire | Devices → Kea v4 | Select Active and sort by expiration | Open the earliest lease | Check exact expiration and lifetime. Clear filters to return. |
| Give a client a fixed address | Open a dynamic Kea lease | Create reservation → current address and identity filled in | Keep or change IP and hostname → Review | Authenticate and save → read back → review shared apply → check renewal. |
| Change a reserved address | Open a reserved lease | Edit reservation → compare live and configured addresses | Change only the IP → review previous and proposed values | Apply when ready. The current lease remains until the client renews. |
| Find the right Dnsmasq host | Open a Dnsmasq lease | Look up the hardware address or client ID in Hosts | Inspect the match or choose Add host from lease when there is no match | Review, save, then apply Dnsmasq separately. |

## Advanced investigations

| Goal | 1 · Scope | 2 · Drill down | 3 · Decide | 4 · Verify |
| --- | --- | --- | --- | --- |
| Trace a blocked flow | Firewall events → filter blocked traffic | Open an event → copy raw IP, endpoint or rule ID | Find source or destination in Devices | Compare MAC and interface, then return to the original event. An IP alone does not prove identity. |
| Investigate one client | Open a device observation | Open firewall events for that address | Inspect the matching packets or copy a log entry | Compare the timestamps with the client's lease and Kea log. |
| Review an IPv6 delegated prefix | Devices → Kea v6 → search IA_PD or DUID | Open the prefix and copy the full CIDR | Match the subnet and identifier, then review the reservation | Check the new prefix after client renewal. |
| Check a crowded pool | Kea DHCP → select the address range | Turn on Active only | Sort by expiration or isolate dynamic addresses | Open an individual client or hold the pool range to copy it. |
| Resolve a conflict | Enter an address already in use | Review checks for competing leases and reservations | Correct the draft without losing other edits | Repeat the check at authenticated save. No automatic eviction. |
| Inspect in read-only mode | Open a reserved lease | View reservation | Copy individual fields | No save, delete or apply controls. |

## Recovery and boundaries

- If the configured reservation is missing or ambiguous, open the reservation list and inspect the records. Never choose by hostname or IP alone.
- A changed lease, changed reservation, incomplete table or stale session stops a lease-based edit. Refresh the lease and review again.
- Apply reloads shared Kea configuration. A verified configuration write and a renewed client are separate milestones. Deleting a lease is a separate destructive action and never part of changing an address.
- Copy operates on displayed values only. Clipboard entries are limited to the current device and expire after two minutes.
