# Update counter

A tiny Cloudflare Worker that serves Claude Island's Sparkle appcast at
`https://updates.hakusoft.ai/claude-island/appcast.xml`. It fetches the real appcast from GitHub and
adds one to a daily counter and records the random install ID when the app sends one. Update downloads still come straight from GitHub.

## What it counts

Two tables, both keyed by UTC day:

- `checks`: app version (from the `User-Agent`, for example `0.3.4`) and two-letter country, with a count of
  successful update checks.
- `installs`: the random install ID the app sends as `?id=` (a lowercase UUID; anything else is ignored), with
  the app version and country of its latest check that day. This is what counts active copies.

Install-ID rows older than 90 days are deleted by a daily cron (the totals in `checks` have no identifier and are kept) (`17 3 * * *`, the `scheduled` handler in `worker.js`).

## What it never stores

The IP address, the full `User-Agent`, any other header, or any other query parameter. Nothing is logged.
The install ID is random, made by the app, and not derived from the Mac, a name or an account; the app stops
sending it, and deletes it, when the user turns off "Send an anonymous ID with update checks".

## Setup

```sh
cd infra/update-counter
wrangler d1 create claude-island-updates      # put the printed id in wrangler.toml
wrangler d1 execute claude-island-updates --remote --file schema.sql
wrangler deploy
```

The cron trigger is created by `wrangler deploy` from `[triggers]` in `wrangler.toml`.

## Reading the stats

```sh
./stats.sh
```

## Warning

If this Worker or the domain goes down, installed copies stop seeing updates. Keep it simple and keep
`hakusoft.ai` renewed.
