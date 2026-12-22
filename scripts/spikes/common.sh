# Shared helpers for spikes S0–S2. Never prints a token: secrets only ever travel through pipes
# into python3 -I, which prints shapes, lengths, hashes and timestamps.
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NOTES="$ROOT/docs/endpoint-notes.md"
SCRATCH="${CTM_SPIKE_DIR:-/Volumes/Hakusoft/GitHub/claude-island/.claude/worktrees/spikes}"
THROWAWAY="$SCRATCH/ctm-s0-config"     # throwaway CLAUDE_CONFIG_DIR shared by S0 and S2
CLAUDE="${CLAUDE_BIN:-$(command -v claude || echo "$HOME/.npm-global/bin/claude")}"
mkdir -p "$SCRATCH"
note() { printf '%s\n' "$*" >> "$NOTES"; }
stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }
svc_for() { printf 'Claude Code-credentials-%s' "$(printf %s "$1" | shasum -a 256 | cut -c1-8)"; }
# Reads a credential item and prints ONLY: format (json|hex|other), byte length, expiresAt (ms),
# sha256[:12] of the refresh token. Exit 1 when the item does not exist.
cred_shape() {
  security find-generic-password -s "$1" -w 2>/dev/null | python3 -I -c '
import sys, json, hashlib, binascii
raw = sys.stdin.read().strip()
fmt = "json" if raw.startswith("{") else ("hex" if raw and all(c in "0123456789abcdefABCDEF" for c in raw) else "other")
text = raw if fmt != "hex" else binascii.unhexlify(raw).decode("utf-8", "replace")
try:
    data = json.loads(text[text.index("{"):text.rindex("}") + 1])
except ValueError:
    data = {}
o = data.get("claudeAiOauth", {}) if isinstance(data, dict) else {}
rt = o.get("refreshToken") or ""
print(fmt, len(raw), o.get("expiresAt"), hashlib.sha256(rt.encode()).hexdigest()[:12] if rt else "-")
' || return 1
}
