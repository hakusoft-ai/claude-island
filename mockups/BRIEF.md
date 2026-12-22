# Mockup brief — Claude Token Monitor (macOS menu bar app)

Read `/Volumes/Hakusoft/GitHub/claude-island/.dev/proposals/mac-token-monitor/problem-statement.md` for the full request and the two reference apps.

Build ONE self-contained HTML file (inline CSS/JS; Google Fonts allowed; no other network) that shows a realistic macOS desktop
mock (wallpaper, menu bar across the top with the app's status item, a notch at top centre) and lets the
viewer explore the app. Desktop-first at ~1440px wide, but must not break at narrower widths (scale or stack).
Support light and dark (`prefers-color-scheme` plus a toggle in the control strip).

## Control strip (outside the mock desktop, small, top or side)
- **Plan** switcher: `Pro` (5-hour + weekly), `Max 20x` (5-hour + weekly + weekly Fable + weekly Opus), `Ultimate` (weekly + weekly Fable only, NO 5-hour window), `Team` (5-hour + weekly + extra-usage credits).
- **State** switcher: Signed out · Loading · Normal · Near limit (≥85%) · Limit hit · Session expired / error.
- **Surface** switcher: Popover · Dynamic Island (compact ↔ expanded, hover/click to expand) · Settings window · Sign-in.
Every combination must render sensibly. The weekly-only plan must look intentional, not like something is missing.

## Must show
1. **Menu bar status item** — compact readout (configurable style: icon only / % / mini bars / countdown). Show the chosen default.
2. **Popover** — account + plan badge; one meter per usage window the plan has (5-hour session, Weekly all models, Weekly Fable, Weekly Opus, Extra usage credits); reset countdowns ("resets in 2h 14m", "resets Mon 9:00"); pace/forecast hint ("at this pace you'll hit the weekly limit Sat"); last updated + refresh button; footer with Settings / Quit. Rings vs bars style.
3. **Dynamic Island** (notch overlay) — compact pill hugging the notch (left: Claude mark/ring, right: most urgent %/countdown) and an expanded panel with all meters. Show how it behaves per plan and in near-limit/limit-hit states (colour shift, gentle pulse).
4. **Settings window** — sidebar + search (merge both references): General (launch at login, open on), Account (signed-in Claude account, plan detected, sign out, re-authenticate; profiles), **Refresh** (separate intervals for session window and weekly windows, e.g. 30s/1m/2m/5m/15m/manual; adaptive "poll faster near limits"; pause on battery/low power; refresh on wake), Menu Bar (display style), Dynamic Island (on/off, show: always / only when active or near limit, which meter, expanded on hover), Alerts (thresholds 50/75/90/100 per window, reset notifications), Appearance (rings/bars, accent), History, About.
5. **Sign-in** — "Sign in with Claude" via Anthropic (OAuth in browser), with the waiting-for-browser step and success step; note that the session is kept alive automatically.

## Quality bar
Elegant, intuitive, distinctly designed — not generic. Use realistic copy and numbers. Fable is a first-class meter. Avoid emoji. Use your
frontend-design skill (load `frontend-design:frontend-design`). Don't recreate either reference app's branding; this is our own app. Use the working name **"Claude Token Monitor"** in titles and a short wordmark of your choosing for the status item.
Do NOT use Anthropic's logo; use an abstract mark of your own.
