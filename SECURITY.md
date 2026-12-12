# Security policy

Report a suspected vulnerability privately using [GitHub security advisories](https://github.com/Team-AER/opngate/security/advisories/new). Include the OPNGate version or commit, iOS version, affected workflow and a minimal synthetic reproduction. Remove credentials, keys, cookies, hostnames, addresses and personal data. Never attach a live firewall backup.

The main branch receives security fixes. Test changes on an isolated appliance before using them on a production network. Keep an independent recovery path available for changes that affect management access. Give each account only the firewall permissions it needs.

## Reporting an accidental disclosure

Revoke or rotate exposed credentials on the appliance. Removing the profile in OPNGate only deletes the device copy. Report the location of the disclosure through the private channel above without repeating sensitive values.

## Development

Use synthetic transports and reserved example addresses for automated tests. Keep local provisioning, signing files and captured traffic out of the repository. Apply the same review to automated dependency updates as other code changes.
