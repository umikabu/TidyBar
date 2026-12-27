# Security

TidyBar makes no network requests and collects nothing. Its settings (which apps are hidden, profiles, shortcuts) stay in the Mac's preferences. It stores no passwords, keys or personal content, so there is nothing to encrypt.

It asks for two permissions:

- **Full Disk Access** to reach macOS's list of visible menu bar icons (`group.com.apple.controlcenter`), the only protected file it reads or changes.
- **System & App Protection Override** to find a hidden menu bar icon and press it. Optional.

Every release goes through `scripts/check-release.sh`, which stops it if the history or the app contains a secret, network code, test commands or no license.

Releases are signed ad hoc and not notarized by Apple yet. Compare the download with `SHA256SUMS.txt`.

Please report vulnerabilities privately through [GitHub Security Advisories](https://github.com/umikabu/TidyBar/security/advisories/new), not in a public issue.
