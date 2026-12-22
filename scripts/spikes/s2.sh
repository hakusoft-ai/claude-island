#!/bin/sh
# S2: does any NON-inference CLI command refresh an expired token? Runs ONLY against the throwaway
# CLAUDE_CONFIG_DIR from S0, so the user's own sessions are untouched. Never `claude -p`.
# Usage: s2.sh record   (now, and again any time)  |  s2.sh probe  (after expiresAt has passed)
#        s2.sh cleanup  (logout + delete the throwaway folder)
. "$(dirname "$0")/common.sh"
RAW="$THROWAWAY"
SVC=""; for c in "$(svc_for "$RAW")" "$(svc_for "$(python3 -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$RAW")")"; do
  security find-generic-password -s "$c" >/dev/null 2>&1 && SVC="$c" && break
done
[ -n "$SVC" ] || { echo "No throwaway credential. Run s0.sh first."; exit 1; }
# Each probe gets 60 s (macOS has no `timeout`; perl's alarm kills a command that waits for input).
run() { ( cd "$SCRATCH" && env -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN -u CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CONFIG_DIR="$RAW" /usr/bin/perl -e 'alarm 60; exec @ARGV' "$CLAUDE" "$@" </dev/null >/dev/null 2>&1 ) || true; }
case "${1:-record}" in
record)
  note ""; note "## S2 record — $(stamp): $(cred_shape "$SVC") (format len expiresAt refresh-hash)"
  echo "Recorded. Leave this login unused until after expiresAt, then run: s2.sh probe" ;;
probe)
  note ""; note "## S2 probe — $(stamp)"
  BEFORE=$(cred_shape "$SVC"); note "- before: $BEFORE"
  NOW_MS=$(python3 -I -c 'import time; print(int(time.time()*1000))')
  EXP=$(echo "$BEFORE" | awk '{print $3}')
  [ "$EXP" != "None" ] && [ "$NOW_MS" -lt "$EXP" ] && note "- WARNING: token not yet expired (expiresAt $EXP > now $NOW_MS)"
  for cmd in "auth status" "auth status --text" "auth status --json" "doctor" "/usage --allowed-tools \"\""; do
    # shellcheck disable=SC2086
    eval run $cmd
    AFTER=$(cred_shape "$SVC")
    # Refreshed = expiresAt advanced AND refresh-token hash changed.
    REFRESHED=$(printf '%s\n%s\n' "$BEFORE" "$AFTER" | python3 -I -c '
import sys
b, a = [l.split() for l in sys.stdin.read().splitlines()[:2]]
num = lambda v: int(v) if v.isdigit() else -1
print("yes" if num(a[2]) > num(b[2]) and a[3] != b[3] else "no")')
    note "- \`claude $cmd\`: after=$AFTER refreshed=$REFRESHED"
    [ "$REFRESHED" = yes ] && { note "- **keep-alive command: claude $cmd**"; break; }
  done
  echo "Now open an interactive \`CLAUDE_CONFIG_DIR=$RAW claude\` once and confirm it still works; note the result." ;;
cleanup)
  run auth logout
  rm -rf "$RAW"
  note "- S2 cleanup $(stamp): throwaway login logged out and folder removed" ;;
esac
