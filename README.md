# Claude Island

A macOS menu-bar app that shows your Claude and Codex usage in an "island" at the notch.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/readme/01-hero-light.png">
  <img src="docs/readme/01-hero-dark.png" width="880"
       alt="Claude Island on a Mac desktop: usage in the menu bar, an island at the notch, and the open popover. Sample data.">
</picture>

*Claude Island sits in the menu bar and around the notch.*

The screenshots use made-up account data.

## Features

- Claude plan usage for the session and weekly windows, with a pace forecast and alerts.
- Codex usage, read from Codex's local logs.
- A Tokens row, read from local Claude Code and Codex logs.
- Optional API-key spend for Anthropic and OpenAI, using admin keys you provide.
- Automatic updates through Sparkle.

## Screenshots

![A glance tells you where you stand: the island in its compact, near-limit and expanded states. Sample data.](docs/readme/02-island.png)

*The island stays small until you are close to a limit. Point at it for every window.*

![Know when you'll run out, before you do: the pace forecast on track and near its limit. Sample data.](docs/readme/03-pace.png)

*The forecast tells you whether you will make it to the reset, and when you will run out if not.*

![Codex too, read from its own logs: the Codex tab and an island listing both services. Sample data.](docs/readme/04-codex.png)

*Codex limits are read from Codex's own local logs. No second sign-in.*

![See where the tokens went: the Tokens row open, with each running session and new and cached totals. Sample data.](docs/readme/05-tokens.png)

*The Tokens row counts new and cached tokens per session from local logs.*

![Open source, no telemetry: the About page with the version, the MIT licence and the source link.](docs/readme/06-about.png)

*Open source under the MIT licence. No telemetry.*

## Install

Download the latest `.dmg` from the
[releases page](https://github.com/hakusoft-ai/claude-island-releases/releases/latest),
open it, and drag Claude Island to Applications.

Releases are signed with a Developer ID certificate and notarized by Apple. Updates are signed with an
EdDSA key, and Sparkle verifies that signature before installing anything.

## Privacy

Claude Island runs on your Mac. Nothing about how you use it is collected. One thing is counted: how many copies are in use. Each update check carries a random ID for that, and you can turn it off (see Anonymous count).

- **Claude credential.** The app reads the credential Claude Code already stores in your login Keychain
  (the `Claude Code-credentials` item) and uses it only to ask Anthropic for your usage.
- **Network hosts.** The app talks to `api.anthropic.com`, `api.openai.com` (only if you turn on OpenAI API-key
  spend), and `updates.hakusoft.ai` (update checks). Update downloads come from GitHub. Nothing is sent anywhere else.
  `updates.hakusoft.ai` fetches the update feed from GitHub and counts the copies that check in, by app version and
  country. No IP address is stored. The code is in [`infra/update-counter/`](infra/update-counter/).
- **Anonymous count.** The first time it checks for updates, the app makes a random ID and sends it with each update check. That lets
  the counter tell how many separate copies are in use each day and week, not just how many checks arrived. The ID is
  not made from your Mac, your name or any account, and no usage data goes with it. The server deletes an ID 90 days after
  the last check that sent it. To stop it, turn off "Send an anonymous ID with update checks" in Settings › General › Updates: the
  ID is deleted from your Mac and update checks carry on without it. Turning it back on makes a new ID.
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
