# OPNGate privacy

OPNGate connects directly to the OPNsense firewall you select over HTTPS. The app has no developer-operated relay, analytics, advertising or tracking. It does not send your firewall credentials or appliance data to the OPNGate project.

## Connections and data on this device

- **Firewall access.** The app sends sign-in credentials or an API key to the selected firewall to establish access. The firewall receives your requests and may keep its own logs. Following a web admin link opens a separate browser session.
- **Local network discovery.** When you choose discovery, OPNGate uses Bonjour to look for advertised HTTPS services. iOS manages Local Network permission. You can enter a firewall manually.
- **Saved credentials.** Saved web logins, API keys and their connection details are stored in this device’s Keychain with synchronization disabled. Saved web passwords require a device passcode and device authentication to retrieve. Turn off **Remember this login** for one-time codes. Web session cookies are temporary.
- **Copy actions.** Using an OPNGate copy button places the selected value on the local clipboard for up to two minutes. Other apps can receive the value when you paste it.
- **Local preferences and records.** Display and reconnect preferences are stored in app settings. Change receipts record the action label, time, profile identifier and reported status. Receipts and firmware recovery records use iOS file protection and are marked for exclusion from device backups. The app prunes receipts older than seven days when it loads or updates history. It retains the latest firmware recovery record for each profile until replaced or removed with the profile.

Use **Change history → Clear** to remove the current profile’s receipts. In **Profiles**, choose **Forget Credentials** for a web login or **Remove Profile** for an API key to remove its saved data and local history. **Sign Out** ends the local session and leaves saved credentials available. Revoke or rotate credentials on the firewall itself.

## Demo and optional purchase

The onboarding demo is read-only, uses fictional data and does not connect to a firewall or require a login. Each optional, non-consumable App Store purchase unlocks the Supporter badge and custom themes. Apple handles payment and OPNGate uses StoreKit 2 to verify the badge entitlement. The badge does not unlock firewall features. [Apple Privacy Policy](https://www.apple.com/legal/privacy/)

For questions about this policy, see [Support](SUPPORT.md). To report a suspected disclosure privately, follow the [security policy](SECURITY.md).
