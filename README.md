# OPNGate

An independent native OPNsense administration client for iPhone and iPad. SwiftUI, Charts, Network.framework and Keychain. The project website is [aer.app/opngate](https://aer.app/opngate/) and the bundle identifier is `app.aer.opngate`. The client connects directly to the selected appliance. It needs no hosted relay, analytics account or third-party runtime.

**1.0 · Firewall administration.** Reviewed changes reach your firewall. Test on an isolated appliance first, keep an independent recovery path and use the least privilege needed. Production changes, firmware installation and recovery still need operator validation. The onboarding demo offers a read-only walkthrough using fictional data and does not contact an appliance. All firewall features are free. Any one-time supporter purchase unlocks the badge and all four extra color themes.

## Sign in

1. Open the opngate scheme in Xcode and choose an iOS 26+ simulator or device. Select your own team and bundle identifier for physical builds.
2. Enter the firewall HTTPS hostname or address including the port and choose **Verify HTTPS**. Allow local network access when prompted. For private certificates, open **Custom certificate → Get fingerprint** to inspect the SHA-256 fingerprint without sending credentials. Compare it with a trusted copy from your firewall administrator or console. If it matches, tap **Use fingerprint**, then **Verify HTTPS** and confirm the fingerprint before signing in. You can also enter the pin manually. The exact pin replaces normal certificate checks for that origin.
3. Sign in with the OPNsense web GUI username and password. The account needs Diagnostics system information access. **Remember this login** saves one reusable web login per HTTPS origin on this device. Turn it off for one-time codes or combined password and OTP sign-ins. Saving requires a device passcode. Saved credentials are protected by Keychain user presence.
4. When switching apps, OPNGate locks the session. Unlock with Touch ID, Face ID or the device passcode. After a relaunch or session expiry, OPNGate offers to reconnect with the preferred login. An interrupted change is never automatically retried.
5. **Profiles → Sign Out** clears the current local session and automatic reconnect preference. **Forget Credentials** removes a saved web login, pin and local history. Revocation of an account or API key is managed on the firewall.
6. **API profiles** support system-trusted TLS, device-only API keys and Bonjour discovery of advertised HTTPS services. Selecting a saved key requires device authentication. Some appliances require manual entry.

## Manage a firewall

The onboarded account's permissions determine which requests the firewall accepts. The Manage indicator shows that the client supports submitting changes. It does not assert that every action is permitted. Review each operation and authenticate on the device before dispatch. Check the target, result and change history before repeating an interrupted action.

Choose **System**, **Light** or **Dark** from the appearance menu at sign-in or under **Profiles → Display**. The preference stays on the device.

- **Home** shows interface traffic, gateway health, memory, storage, thermal readings, build and uptime when the appliance reports them.
- **Devices** combines DHCP, neighbor, Hostwatch and VPN evidence. The combined list samples up to 250 recent Hostwatch observations. Use **Search all Hostwatch records** to search and page through the full history. Under **Services → Kea DHCP**, inspect IPv4, IPv6, leases, reservations, address pools, delegated prefixes, options and HA.
- **Firewall** includes events, states, rule and alias inspectors. **Browse** provides search, firmware and package inventory, interfaces, VPN, DNS, reports, revision summaries and snapshot information.

- **Administration** supports edits and apply actions for mapped resources, Kea changes, service and power controls, firmware checks and updates, package operations, local backup revision review and snapshot management.
- **Coverage** varies by release, permissions and installed services. Some tools hand off to the appliance web admin. Those links use separate browser authentication. Legacy pages show selected fields in web sessions. VPN key and capture lists expose metadata only.

### Everyday shortcuts

Tap a value marked with the copy icon, or hold a device, lease or firewall event for individual copy commands. Copied values expire after two minutes on this device.

Open **Devices → Kea v4** or **Kea v6** and choose a lease. **Create reservation** fills in the current client. **Edit reservation** opens the matching saved record. Review and save, then apply when ready. The new address takes effect when the client renews. **Devices → Dnsmasq** links leases to host records.

See the [operator storyboard](Docs/Workflows.md) for investigation, filtering, conflict handling and verification.

See [Support](SUPPORT.md), [Privacy](PRIVACY.md), the [navigation inventory](Docs/Inventory.md), [engineering notes](Docs/Engineering.md) and the [security policy](SECURITY.md).

## Build and contribute

Run `swift test` to test OpnGateKit. Run `Scripts/test.sh` on a Mac with Xcode and an iOS simulator. Set `SIMULATOR_ID` to choose a specific simulator. Run `xcodegen generate` after adding sources or changing `project.yml`. Commit the generated project with structural changes. Use synthetic fixtures for all tests. See [engineering notes](Docs/Engineering.md) for regeneration and release validation.

Original code uses the [MIT license](LICENSE). The catalog derives from [OPNsense core](App/Resources/OPNsense-LICENSE.txt) and [plugins](App/Resources/Plugins-LICENSE.txt). Their notices ship in the app. This project has no affiliation with or endorsement from OPNsense or Deciso.
