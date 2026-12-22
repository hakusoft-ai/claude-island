#!/bin/sh
# S0: TTY-less sign-in, `security -w` format on this macOS, and the Keychain service name a custom
# CLAUDE_CONFIG_DIR gets (raw vs canonical hash). Needs YOU to finish one browser sign-in.
. "$(dirname "$0")/common.sh"
note ""; note "## S0 — $(stamp)"
note "- macOS $(sw_vers -productVersion), claude $("$CLAUDE" --version 2>/dev/null | head -1)"
note "- auth status --json keys: $("$CLAUDE" auth status --json 2>/dev/null | python3 -I -c 'import sys,json; d=json.load(sys.stdin); print(sorted(d), {k:d.get(k) for k in ("loggedIn","authMethod","subscriptionType","planTier","loginExpiresAt")})')"
note "- default item shape (format, length, expiresAt, refresh-hash): $(cred_shape 'Claude Code-credentials' || echo 'absent')"
rm -rf "$THROWAWAY"; mkdir -p "$THROWAWAY"
RAW="$THROWAWAY"; CANON=$(python3 -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$RAW")
note "- throwaway dir raw=$RAW canonical=$CANON"
note "- candidate services: raw=$(svc_for "$RAW") canonical=$(svc_for "$CANON") raw-with-slash=$(svc_for "$RAW/")"
echo "A browser window opens. Sign in with the SAME Claude account, then come back here."
( cd "$SCRATCH" && env -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN -u CLAUDE_CODE_OAUTH_TOKEN \
    CLAUDE_CONFIG_DIR="$RAW" "$CLAUDE" auth login --claudeai </dev/null >"$SCRATCH/s0-login.log" 2>&1 ) &
PID=$!
i=0; FOUND=""
while [ $i -lt 100 ] && [ -z "$FOUND" ]; do
  sleep 3; i=$((i + 1))
  for svc in "$(svc_for "$RAW")" "$(svc_for "$CANON")"; do
    security find-generic-password -s "$svc" >/dev/null 2>&1 && FOUND="$svc"
  done
done
wait $PID 2>/dev/null; STATUS=$?
note "- auth login without a TTY: exit=$STATUS after ~$((i * 3)) s; log tail: $(tail -c 300 "$SCRATCH/s0-login.log" | tr '\n' ' ' | python3 -I -c 'import sys,re; print(re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+", "<email>", sys.stdin.read()))')"
if [ -n "$FOUND" ]; then
  note "- **service created: $FOUND** (raw=$(svc_for "$RAW"), canonical=$(svc_for "$CANON"))"
  note "- throwaway item shape: $(cred_shape "$FOUND")"
else
  note "- no credential item appeared within 5 min (TTY needed? -> Terminal .command fallback is required)"
  note "- items present: $(security dump-keychain 2>/dev/null | grep -o '"Claude Code-credentials[^"]*"' | sort -u | tr '\n' ' ')"
fi
note "- identity file present in throwaway dir: $(test -f "$RAW/.claude.json" && python3 -I -c 'import json,sys; o=json.load(open(sys.argv[1])).get("oauthAccount",{}); print(sorted(o))' "$RAW/.claude.json" || echo no)"
echo "S0 recorded in $NOTES. Keep $THROWAWAY for S2."
