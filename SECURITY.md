# Security Policy

Mboxer is designed to inspect untrusted, archived email safely and locally:

- **Read-only**: your `.mbox`, `.zip`, `.tgz`, Apple Mail, and Thunderbird files are never modified.
- **Offline by default**: HTML scripts are blocked, remote images are blocked unless you explicitly load them, sender avatars and online DKIM/DMARC DNS re-checks are off by default, and on-device Apple Intelligence summaries run locally on your Mac.
- **No telemetry**: the only optional outbound network calls are user-initiated (remote images, sender avatars, online DKIM checks, checking GitHub for a new version, or fetching the GitHub star count in Settings › About). Mboxer asks once whether to check for updates automatically and makes no update request before you say yes. Updates are verified against a signing key built into the app, and you confirm each install.

## Reporting a Vulnerability

If you discover a security vulnerability — such as script execution in the HTML reader, unintended network requests, path traversal during archive unpacking or attachment export, or unsafe parsing of malformed messages — please report it privately instead of opening a public issue:

1. Use [GitHub Security Advisories](https://github.com/thomasporro/mboxer/security/advisories/new) to report the issue privately to the maintainer.
2. Include a minimal, synthetic proof-of-concept (never private email data) and your macOS and Mboxer versions.

We will acknowledge reports as soon as possible and coordinate a fix before public disclosure.
