#!/bin/sh
# Active copies and update-check counts. Needs wrangler logged in; reads the remote D1 database.
set -eu
cd "$(dirname "$0")"
DB=claude-island-updates

echo "== Active copies per day (last 14 days) =="
wrangler d1 execute "$DB" --remote --command "SELECT day, COUNT(DISTINCT install) AS copies FROM installs WHERE day >= date('now','-13 days') GROUP BY day ORDER BY day DESC"

echo "== Active copies over the last 7 and 30 days =="
wrangler d1 execute "$DB" --remote --command "SELECT (SELECT COUNT(DISTINCT install) FROM installs WHERE day >= date('now','-6 days')) AS last_7_days, (SELECT COUNT(DISTINCT install) FROM installs WHERE day >= date('now','-29 days')) AS last_30_days"

echo "== Last 7 days, active copies by version =="
wrangler d1 execute "$DB" --remote --command "SELECT version, COUNT(DISTINCT install) AS copies FROM installs WHERE day >= date('now','-6 days') GROUP BY version ORDER BY copies DESC"

echo "== Update checks per day (last 14 days) =="
wrangler d1 execute "$DB" --remote --command "SELECT day, SUM(n) AS checks FROM checks WHERE day >= date('now','-13 days') GROUP BY day ORDER BY day DESC"

echo "== Update checks, last 7 days by version =="
wrangler d1 execute "$DB" --remote --command "SELECT version, SUM(n) AS checks FROM checks WHERE day >= date('now','-6 days') GROUP BY version ORDER BY checks DESC"

echo "== Update checks, last 7 days, top 15 countries =="
wrangler d1 execute "$DB" --remote --command "SELECT country, SUM(n) AS checks FROM checks WHERE day >= date('now','-6 days') GROUP BY country ORDER BY checks DESC LIMIT 15"
