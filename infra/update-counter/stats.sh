#!/bin/sh
# Update-check counts. Needs wrangler logged in; reads the remote D1 database.
set -eu
cd "$(dirname "$0")"
DB=claude-island-updates

echo "== Checks per day (last 14 days) =="
wrangler d1 execute "$DB" --remote --command "SELECT day, SUM(n) AS checks FROM checks WHERE day >= date('now','-13 days') GROUP BY day ORDER BY day DESC"

echo "== Last 7 days by version =="
wrangler d1 execute "$DB" --remote --command "SELECT version, SUM(n) AS checks FROM checks WHERE day >= date('now','-6 days') GROUP BY version ORDER BY checks DESC"

echo "== Last 7 days, top 15 countries =="
wrangler d1 execute "$DB" --remote --command "SELECT country, SUM(n) AS checks FROM checks WHERE day >= date('now','-6 days') GROUP BY country ORDER BY checks DESC LIMIT 15"
