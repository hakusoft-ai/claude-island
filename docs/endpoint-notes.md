# Endpoint notes

The single written definition of the usage request (mirrored by `UsageEndpoint` in
`Packages/TokenMonitorCore/Sources/TokenMonitorServices/UsageSource.swift`). Spike results are
appended below by `scripts/spikes/s0.sh`, `s1.py`, `s2.sh`. Nothing here may contain a token,
email or account UUID.

## Request (P1, decided 2026-11-19)

```
GET https://api.anthropic.com/api/oauth/usage
Authorization: Bearer <Claude Code access token, read in memory per request>
anthropic-beta: oauth-2025-04-20
User-Agent: ClaudeIsland/<CFBundleShortVersionString>   (`UsageEndpoint.userAgent`; the S1 spike used ClaudeTokenMonitor/)
Accept: application/json
```

- Token source: Keychain `Claude Code-credentials` (custom dir: `-<sha256(raw dir)[:8]>`, then
  canonical), else `<configDir>/.credentials.json`. Never stored or written.
- Throttle: floor 15 min, 4 requests / rolling 60 min, `Retry-After` honoured (0/missing = floor).
- Keep-alive command: `claude doctor` (S2, 2026-11-20: the only probe that refreshed an idle sign-in; exits at once without a TTY). Wired via `ClaudeCLI.live`, counts against the budget, at most once per 30 min, only after a 401.

## Passive request log (S3)

Exported from Settings > Refresh > Request log (CSV). Lower the floor only after a week with no 429.

## S1 — 2026-11-19T19:11:22Z
- UA `ClaudeTokenMonitor/0.1.0`, anthropic-beta oauth-2025-04-20: **HTTP 200**
- Retry-After: None
- top-level shape: {'five_hour': 'NoneType', 'seven_day': 'dict', 'seven_day_oauth_apps': 'NoneType', 'seven_day_opus': 'NoneType', 'seven_day_sonnet': 'NoneType', 'seven_day_cowork': 'NoneType', 'seven_day_omelette': 'NoneType', 'tangelo': 'NoneType', 'iguana_necktie': 'NoneType', 'omelette_promotional': 'NoneType', 'nimbus_quill': 'NoneType', 'cinder_cove': 'NoneType', 'copper_kite': 'NoneType', 'brass_thimble': 'NoneType', 'harbor_lantern': 'NoneType', 'maple_sundial': 'NoneType', 'wattle_ember': 'NoneType', 'promo_credits': 'NoneType', 'amber_ladder': 'NoneType', 'granite_teacup': 'NoneType', 'amber_cistern': 'NoneType', 'amber_cistern_offer': 'NoneType', 'juniper_tide': 'NoneType', 'cedar_ember': 'NoneType', 'starry_waterfall': 'NoneType', 'amber_gauge': 'NoneType', 'pace': 'NoneType', 'indicator': 'NoneType', 'extra_usage': 'dict', 'limits': 'list[2]', 'spend': 'dict', 'member_dashboard_available': 'bool', 'seven_day_breakdown': 'dict', 'weekly_scoped_shares': 'list[1]'}
- limits[] (kind, group, display_name): [('weekly_all', 'weekly', None), ('weekly_scoped', 'weekly', 'Fable')]
- golden fixture saved: live_ultra.json (2982 bytes; trimmed by hand to the fields the normalizer reads, plus four null keys)

## S0 — 2026-11-19T19:50:35Z
- macOS 27.0.1, claude 2.1.322 (Claude Code)
- auth status --json keys: ['analyticsDisabled', 'apiProvider', 'authMethod', 'configDirectory', 'email', 'loggedIn', 'loginExpiresAt', 'orgId', 'orgName', 'planTier', 'projectsDirectory', 'storedClaudeAiLogin', 'subscriptionType'] {'loggedIn': True, 'authMethod': 'claude.ai', 'subscriptionType': 'max', 'planTier': 'max_20x', 'loginExpiresAt': None}
- default item shape (format, length, expiresAt, refresh-hash): json 897 1795129659651 fa74fa3f58b3
- throwaway dir raw=/Volumes/Hakusoft/GitHub/claude-island/.claude/worktrees/spikes/ctm-s0-config canonical=/Volumes/Hakusoft/GitHub/claude-island/.claude/worktrees/spikes/ctm-s0-config
- candidate services: raw=Claude Code-credentials-9ea8d911 canonical=Claude Code-credentials-9ea8d911 raw-with-slash=Claude Code-credentials-23a0e487
- auth login without a TTY: exit=0 after ~18 s; log tail: +user%3Aprofile+user%3Ainference+user%3Asessions%3Aclaude_code+user%3Amcp_servers+user%3Afile_upload+user%3Aplugins&code_challenge=yWF5M0lsWLnKHKlGEPz21W-4nxWjo_gJ9L2jMrZfJIQ&code_challenge_method=S256&state=SxmgoAr3H73m_14Pntae8-yo1gdUAyRXDkcnXUjD9Fo Paste code here if prompted > Login successful. 
- **service created: Claude Code-credentials-9ea8d911** (raw=Claude Code-credentials-9ea8d911, canonical=Claude Code-credentials-9ea8d911)
- throwaway item shape: json 559 1795146660581 f927f481e20f
- identity file present in throwaway dir: ['accountCreatedAt', 'accountUuid', 'billingType', 'ccOnboardingFlags', 'claudeCodeTrialDurationDays', 'claudeCodeTrialEndsAt', 'displayName', 'emailAddress', 'fullName', 'hasExtraUsageEnabled', 'organizationName', 'organizationRateLimitTier', 'organizationRole', 'organizationType', 'organizationUuid', 'planDisplayName', 'profileFetchedAt', 'seatTier', 'subscriptionCreatedAt', 'userRateLimitTier', 'workspaceRole']

## S2 record — 2026-11-19T19:51:30Z: json 559 1795146660581 f927f481e20f (format len expiresAt refresh-hash)

## S2 probe — 2026-11-20T04:01:37Z
- before: json 559 1795146660581 f927f481e20f
- `claude auth status`: after=json 559 1795146660581 f927f481e20f refreshed=no
- `claude auth status --text`: after=json 559 1795146660581 f927f481e20f refreshed=no
- `claude auth status --json`: after=json 559 1795146660581 f927f481e20f refreshed=no
- `claude doctor`: after=json 559 1795176098787 584ed6f0a6a2 refreshed=yes
- **keep-alive command: claude doctor**
- S2 cleanup 2026-11-20T04:01:40Z: throwaway login logged out and folder removed

## Prepaid credits — 2026-12-01

```
GET https://api.anthropic.com/api/oauth/organizations/{organizationUuid}/prepaid/credits
```

- Accepts the Claude Code OAuth token with exactly the same headers as the usage request.
  `organizationUuid` comes from `oauthAccount.organizationUuid` in `.claude.json` (hex digits and
  dashes only; anything else is never put in the path).
- Keys read: `balance.credits.amount_minor` (else top-level `amount`), `balance.credits.exponent`
  (else 2), `currency` (else USD), and `tranches[].granted_amount_minor_units` plus the same key in
  `promo_tranches[]` (summed; unknown when absent or smaller than the balance).
- `/api/organizations/{id}/prepaid/credits` (without `oauth/`) rejects OAuth tokens: 403
  `oauth_token_not_accepted`.
- `/api/oauth/usage` `spend.used` lags the balance, so the balance is the figure to trust.
- The app fetches it best-effort, once per usage cycle, only when extra usage (`spend`) is enabled.
  It is not a budgeted request (8 s timeout), and a failure only means no new balance: the last one is carried
  for up to 2 hours with its own reading time.

## Admin API: API key spend — 2026-12-04

Opt-in and off by default (Settings > API keys). The Claude Code OAuth token cannot call any of
these: they need an **Admin API key** (`sk-ant-admin...`) or an **API key with Scope: Organization**
(Console > API keys > Create key), pasted into Settings. Keys limited to one workspace are refused. It is stored in the login Keychain (service
`ai.hakusoft.claudeisland.admin-api-key`) and deleted when the switch goes off. Switched off, the app
makes no Admin API call. These requests are separate from the usage request and its budget.

```
x-api-key: <Admin or organization-scoped key, read from the Keychain per request>
anthropic-version: 2026-10-21
User-Agent: ClaudeIsland/<CFBundleShortVersionString>
Accept: application/json

GET https://api.anthropic.com/v1/organizations/me
GET https://api.anthropic.com/v1/organizations/api_keys?limit=1000[&after_id=<last_id>]
GET https://api.anthropic.com/v1/organizations/workspaces?limit=1000&include_default=true[&after_id=<last_id>]
GET https://api.anthropic.com/v1/organizations/analytics/cost
      ?starting_at=<UTC, whole hour>&ending_at=<UTC, whole hour>&group_by[]=api_key_id&limit=1000[&page=<next_page>]
      anthropic-beta: analytics-usage-cost-2026-08-24   (this call only)
```

- `me`: `name` is the organization name shown beside "Connected"; it also proves the key works before it is saved.
- `api_keys`: `id`, `name`, `status` (`active` | `inactive` | `expired` | `archived`; anything else counts
  as inactive), `partial_key_hint` (shown as its last four characters), `scope` (`{"type":"workspace",
  "workspace_id"}` or `{"type":"organization"}`; an older top-level `workspace_id`, null for the default
  workspace, is also read). Paged by `has_more` and `last_id` (sent back as `after_id`).
- `workspaces`: `id` to `name`. `include_default=true` is needed or the default workspace is missing.
  A failure here only costs the names (a key with a workspace id then reads "Workspace"; "Default" is only
  for keys without one).
- `analytics/cost`: no `time_bucket_width`, so each row is one key's total for the range. `group.api_key_id`
  (null = usage no key authenticated, ignored), `cost.amount` is a decimal string in cents with six
  decimals (`"41280.000000"` is $412.80). `data_refreshed_at` is shown as "as of ..."; paged by `has_more`
  and `next_page` (sent back as `page`). The range is at most 31 days, starts no earlier than
  2026-01-01Z and within 365 days, and both ends round down to the hour. Calendar month = 00:00 UTC on
  the 1st until now (the Console's month, not the local one); in the first hour of a month there is nothing
  to ask for and no cost call is made. Last 30 days = now minus 30 days. A cursor that repeats, or
  `has_more` still true after 20 pages, is treated as a malformed reply.
- If only the cost call fails, the keys still list and amounts show "—" with "Spend unavailable: ...".
- Data lags about 4 hours (up to a day) and is revised until about 7 days after month end.
- 401 or 403: the key was rejected (revoked, or not an Admin or organization-scoped key); polling stops
  until a new key is saved. 400, 404, 405, 422: Anthropic does not accept the request ("HTTP n"); also not
  retried until a new key is saved. 429: back off. 5xx and the rest: retried in 5 minutes. All keep the
  last good numbers and show their age. Refreshes run at most every 15 minutes, and when
  the popover opens on data older than that.
- Per-key budgets are the user's own numbers (Anthropic has no per-key budget); they live in preferences,
  never the Admin key.
