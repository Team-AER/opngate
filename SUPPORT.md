# OPNGate support

OPNGate is an independent OPNsense client for iPhone and iPad running iOS or iPadOS 26 or later. Available features depend on your firewall’s version, account permissions and installed plugins.

## Connection and sign-in

- Enter your firewall’s HTTPS management address and port. Your device must be able to reach the firewall over your local network or VPN. If discovery finds nothing, enter the address manually and check OPNGate’s Local Network permission in Settings.
- Verify a custom certificate’s SHA-256 fingerprint through an independent trusted channel before accepting it. Verify again if the certificate changes.
- For web sign-in, use an OPNsense account with Diagnostics system information access and the minimum privileges needed for your work. Turn off **Remember this login** for one-time codes or a password combined with a one-time code.
- If a change times out or the connection drops, check the firewall’s current state and **Change history** before repeating it. Use an independent console for recovery if management access is lost.

## Demo and Supporter badge

Choose **Explore demo → Enter demo** at sign-in to explore fictional data in read-only mode. Open **API profiles → Color theme** to choose Copper, Cobalt, Violet, Graphite or Black. Black uses a pure black background and Dark appearance. Switching to another color theme restores your previous appearance. Copper and the System, Light and Dark appearance settings are free. A single purchase at any tier unlocks all extra themes and the Supporter badge. All firewall features stay free. If it is missing, check that you’re using the Apple Account that made the purchase. Select **Support OPNGate → Restore Purchases**. For billing or refunds, contact [Apple Support](https://support.apple.com/billing).

## Report a problem

Use the [OPNGate issue tracker](https://github.com/Team-AER/opngate/issues) for app bugs and feature requests. Include the app version, iOS or iPadOS version, OPNsense version, affected screen and steps to reproduce. Describe what you expected and what happened. Use fictional data in examples and redact screenshots. Leave out credentials, network addresses, private logs, backups and other private information.

Report suspected vulnerabilities and accidental disclosures privately through the [security policy](SECURITY.md).
