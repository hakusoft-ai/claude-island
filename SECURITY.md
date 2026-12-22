# Security policy

## Supported versions

Only the latest release is supported. Update to it before reporting.

## Reporting a vulnerability

Please report privately, not in a public issue.

- Preferred: GitHub private vulnerability reporting. Open the repository's Security tab and choose
  "Report a vulnerability".
- Or email support@hakusoft.ai.

Include the app version, macOS version, and steps to reproduce. Do not include real tokens or personal data.

We aim to reply within a week.

## In scope

- Handling of credentials (the Claude Code credential read from the Keychain, and admin keys stored by the app).
- Update signing and verification (Sparkle and the EdDSA key).
- The release scripts in `scripts/`.

## Releases

Fixes ship only when the maintainer makes a release. A merged fix does not reach users until then.
