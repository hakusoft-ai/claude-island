# Contributing

Thanks for helping with Claude Island.

## Workflow

1. Fork the repository and create a branch.
2. Make a small, focused change.
3. Run `scripts/test.sh`. It must pass, and no single test may take longer than 2 seconds.
4. Open a pull request and fill in the template.

Setup is described in the [README](README.md#build-from-source).

## Rules

- **Anything users see** (UI, copy, flows) needs an issue first, with a mockup or screenshot agreed before you
  write code.
- **No new network hosts, telemetry or third-party dependencies** without discussing it in an issue first.
- **Keep secrets out of commits.** No tokens, keys, emails or personal data, including in test fixtures
  and screenshots.
- **Keep pull requests small and focused.** One change per pull request.

## Commit style

`<type>: <description>`, where type is one of `feat`, `fix`, `refactor`, `docs`, `test`, `chore`, `perf`, `ci`.

## Releases

Only the maintainer makes releases, locally, with `scripts/release.sh` and `scripts/publish-release.sh`.
A merged pull request does not reach users until the maintainer ships a release.

## Security

Do not report vulnerabilities in public issues. See [SECURITY.md](SECURITY.md).
