# Claude Island

A macOS menu-bar app that shows your Claude and Codex usage in an "island" at the notch.

![Claude Island, dark appearance, with sample data](mockups/shots/claude-island-dark.jpg)

The screenshot uses made-up account data.

## Features

- Claude plan usage for the session and weekly windows, with a pace forecast and alerts.
- Codex usage, read from Codex's local logs.
- A Tokens row, read from local Claude Code and Codex logs.
- Optional API-key spend for Anthropic and OpenAI, using admin keys you provide.
- Automatic updates through Sparkle.

## Install

Download the latest `.dmg` from the
[releases page](https://github.com/hakusoft-ai/claude-island-releases/releases/latest),
open it, and drag Claude Island to Applications.

Releases are signed with a Developer ID certificate and notarized by Apple. Updates are signed with an
EdDSA key, and Sparkle verifies that signature before installing anything.

## Privacy

Claude Island runs on your Mac and has no server of its own. There is no telemetry or analytics in the app. The only thing counted is how many copies check for updates (see Network hosts).

- **Claude credential.** The app reads the credential Claude Code already stores in your login Keychain
  (the `Claude Code-credentials` item) and uses it only to ask Anthropic for your usage.
- **Network hosts.** The app talks to `api.anthropic.com`, `api.openai.com` (only if you turn on OpenAI API-key
  spend), and `updates.hakusoft.ai` (update checks). Update downloads come from GitHub. Nothing is sent anywhere else.
  `updates.hakusoft.ai` fetches the update feed from GitHub and keeps a daily count of checks by app version and
  country. No IP address or other identifier is stored. The code is in [`infra/update-counter/`](infra/update-counter/).
- **Local logs.** Codex usage and the Tokens row are computed from log files on your disk
  (`~/.codex` and Claude Code's local files). Those files are read in place and not uploaded.
- **Admin keys.** If you turn on API-key spend, the Anthropic or OpenAI admin key you enter is stored in your
  login Keychain, under its own item, and sent only to that provider.
- **Optional live feed.** If you enable it, the app edits Claude Code's `settings.json` to add a status-line
  wrapper that chains your existing command. Turning it off restores the previous value.

## Requirements

macOS 14 or later.

## Build from source

You need current Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
scripts/test.sh          # Swift package tests, then a Debug app build
scripts/build.sh Debug   # Debug app build only
```

Without an Apple Development certificate in your keychain, Debug builds are ad-hoc signed.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem, see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
