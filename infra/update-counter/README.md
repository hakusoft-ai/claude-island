# Update counter

A tiny Cloudflare Worker that serves Claude Island's Sparkle appcast at
`https://updates.hakusoft.ai/claude-island/appcast.xml`. It fetches the real appcast from GitHub and
adds one to a daily counter. Update downloads still come straight from GitHub.

## What it counts

One row per UTC day, app version (from the `User-Agent`, for example `0.3.4`) and two-letter country,
with a count of successful update checks.

## What it never stores

The IP address, the full `User-Agent`, any other header, or any identifier. Nothing is logged.

## Setup

```sh
cd infra/update-counter
wrangler d1 create claude-island-updates      # put the printed id in wrangler.toml
wrangler d1 execute claude-island-updates --remote --file schema.sql
wrangler deploy
```

## Reading the stats

```sh
./stats.sh
```

## Warning

If this Worker or the domain goes down, installed copies stop seeing updates. Keep it simple and keep
`hakusoft.ai` renewed.
