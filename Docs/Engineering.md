# Implementation and release checks

## Architecture

- `App/OpnGateApp.swift` owns a main-actor workspace. A profile change rebuilds the root navigation and invalidates the old transport. Compact width uses five tabs. Regular width uses a sidebar with independent navigation histories.
- `Sources/OpnGateKit` has no UI dependencies. It handles mixed JSON shapes, option selection, nested patches, traffic series and the controller mapping. The only transport operations are request and invalidate.
- `App/Connection/RouterSession.swift` keeps cookies in memory, blocks redirects, validates the login form and checks the appliance identity after sign-in. The default is iOS TLS trust. Optional exact certificate pins require human verification. `CertificateFingerprint.swift` inspects the selected host and port in a separate TLS handshake, rejects the peer after hashing the leaf DER, and never sends HTTP data. The lookup and sign-in share the same digest implementation. Only explicit selection fills the editable pin field. A per-install `Library/Application Support/LocalRouter.json` can supply an address, SHA-256 fingerprint and expiry display text. Never include this file or real credentials in the app bundle.
- `App/Connection/WebVault.swift` saves a device-only Keychain record with passcode-set protection and user presence. The password, username, pin and verified appliance name stay inside the protected payload. An opaque preference selects the last web login. Sign Out clears that preference. Forget removes the record. The app locks on backgrounding.
- `App/Connection/HTTPSClient.swift` implements the separate system-trusted API-key path. API profiles use a different Keychain service. Use accounts with appropriate firewall privileges.
- `App/Workspace.swift` routes ordinary requests through `ReadPolicy`. A separate administration path requires an active human session, device authentication, preflight and a durable receipt. Only the workspace can create a reviewed change. Both live transports send that change as a JSON POST. A session switch or background lock during review cancels submission. An expired session can trigger another login, but never a replay of a change.
- Tests start with synthetic transports. Use the `-NoLocalRouter` launch argument for UI tests. The `-ReadOnlyAutomation` argument also prevents control requests, stored web sign-ins and provisioned targets. Never exercise write paths against production during automation.

## Monitoring boundaries

- The password transport has a separate fixed list of 12 GET-only HTML pages in `LegacyPage`. It accepts no arbitrary paths, redirects or query strings. The 2 MiB response limit and libxml2 HTML parser run before rendering selected fields. External resource loading and JavaScript are disabled. API-key sessions cannot use those reads. The reader only supports recognized controls and specific table layouts.
- Appliance responses can contain sensitive fields. In particular, the VPN search APIs can include key material and legacy HTML can include passwords. `InventoryPage` and `LegacySnapshot` discard everything except the specified display fields. Keep raw responses out of storage, analytics and logs. Never expand this into a generic HTML or key viewer.
- PF statistics reads use the five named sections. Monit reads the daemon state before attempting the XML report. Ordinary firmware refresh reads cached information and processor metadata. A fresh firmware check requires a reviewed operation. For log retrieval only the empty JSON POST to `core/firmware/log/0` is eligible. The clear variant is blocked.
- Devices reads a sorted Hostwatch page with a 250-row limit and links to the searchable 50-row history. The first empty live events response is confirmed after three seconds, then the normal eight-second refresh interval resumes.
- Panels with action restrictions explain what would require a change or a new diagnostic. Browser links are user-initiated, outside the app session and subject to separate appliance privileges.

## Upstream evidence

The generated catalog uses [core 26.7.11](https://github.com/opnsense/core/tree/92892df20aa292957c5609b75c0d7c2bfd29ada6) and [the stable 26.7 plugin tree](https://github.com/opnsense/plugins/tree/79dbe8caaa0445850861a360923566638a10ec7f). Check out those revisions in separate directories. The generator consumes their local XML forms, menus and tier declarations. It specializes the shared FRRouting redistribution form for BGP, OSPF and OSPFv3.

```sh
python3 Scripts/catalog.py /path/to/core /path/to/plugins
Scripts/coverage.sh
swift Scripts/Icon.swift
xcodegen generate
Scripts/test.sh
```

When updating pinned sources, review controller methods, action names, request methods, envelopes, validation shapes, partial update semantics and service reload effects. Check dynamic actions such as [Unbound forward and DoT](https://github.com/opnsense/core/blob/92892df20aa292957c5609b75c0d7c2bfd29ada6/src/opnsense/mvc/app/controllers/OPNsense/Unbound/Api/SettingsController.php). Review [mutable model updates](https://github.com/opnsense/core/blob/92892df20aa292957c5609b75c0d7c2bfd29ada6/src/opnsense/mvc/app/controllers/OPNsense/Base/ApiMutableModelControllerBase.php) and [firmware actions](https://github.com/opnsense/core/blob/92892df20aa292957c5609b75c0d7c2bfd29ada6/src/opnsense/mvc/app/controllers/OPNsense/Core/Api/FirmwareController.php) before enabling mutations on further releases. Preserve the two upstream license files and update them when the upstream notices change.

## Release verification

Run `Scripts/test.sh` with synthetic inputs. The mount suite verifies presentation and read routing, not controller compatibility. Test Keychain prompts and recovery on a real passcode-protected device. Test changes, reboot, rollback and firmware upgrade against an isolated appliance with verified backups and console access. Never use a live installation as a CI target.

The web session uses the [OPNsense login form](https://github.com/opnsense/core/blob/92892df20aa292957c5609b75c0d7c2bfd29ada6/src/www/authgui.inc), [CSRF handling](https://github.com/opnsense/core/blob/92892df20aa292957c5609b75c0d7c2bfd29ada6/src/www/csrf.inc) and [MVC session access checks](https://github.com/opnsense/core/blob/92892df20aa292957c5609b75c0d7c2bfd29ada6/src/opnsense/mvc/app/controllers/OPNsense/Base/ApiControllerBase.php). This integration can change between releases. API profiles follow the [API guide](https://docs.opnsense.org/development/how-tos/api.html).

Never attach private addresses, credentials, raw firewall responses, screenshots of real client data, developer profiles or backups to a public report. Use synthetic reproductions.
