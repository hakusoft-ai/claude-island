"""S1: does /api/oauth/usage accept an honest User-Agent? One request; varies ONLY the UA.
Prints status, Retry-After and the body's shape. Saves the body, redacted, as the golden fixture.
Run: python3 -I scripts/spikes/s1.py <repo-root> [version]"""
import hashlib, json, re, subprocess, sys, urllib.error, urllib.request, binascii, os, datetime

root = sys.argv[1]
version = sys.argv[2] if len(sys.argv) > 2 else "0.1.0"
# One request per 15 minutes, the app's own floor: a second run inside it is refused, not sent.
scratch = os.environ.get("CTM_SPIKE_DIR", "/Volumes/Hakusoft/GitHub/claude-island/.claude/worktrees/spikes")
os.makedirs(scratch, exist_ok=True)
last_path = os.path.join(scratch, "s1-last-request")
if os.path.exists(last_path) and datetime.datetime.now().timestamp() - os.path.getmtime(last_path) < 15 * 60:
    sys.exit("S1 refused: the last S1 request was under 15 minutes ago (the app's floor). Nothing was sent.")
raw = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", "Claude Code-credentials", "-w"],
                     capture_output=True, text=True, check=True).stdout.strip()
text = raw if raw.startswith("{") else binascii.unhexlify(raw).decode("utf-8", "replace")
token = json.loads(text[text.index("{"):text.rindex("}") + 1])["claudeAiOauth"]["accessToken"]
del raw, text
req = urllib.request.Request("https://api.anthropic.com/api/oauth/usage", method="GET", headers={
    "Authorization": "Bearer " + token, "anthropic-beta": "oauth-2025-04-20",
    "User-Agent": "ClaudeTokenMonitor/" + version, "Accept": "application/json"})
del token
open(last_path, "w").close()   # stamped before sending, so a crash still counts
try:
    with urllib.request.urlopen(req, timeout=20) as resp:
        status, headers, body = resp.status, dict(resp.headers), resp.read()
except urllib.error.HTTPError as err:
    status, headers, body = err.code, dict(err.headers), err.read()

def redact(s):
    s = re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", "<email>", s)
    s = re.sub(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", "<uuid>", s)
    return re.sub(r"sk-ant-[A-Za-z0-9_-]+", "sk-ant-<redacted>", s)

body_text = redact(body.decode("utf-8", "replace"))
try:
    parsed = json.loads(body_text)
    shape = {k: (type(v).__name__ if not isinstance(v, list) else f"list[{len(v)}]") for k, v in parsed.items()}
    kinds = [(e.get("kind"), e.get("group"), (e.get("scope") or {}).get("model", {}).get("display_name")) for e in parsed.get("limits") or []]
except Exception:
    parsed, shape, kinds = None, "not JSON", []
stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
notes = os.path.join(root, "docs", "endpoint-notes.md")
with open(notes, "a") as f:
    f.write(f"\n## S1 — {stamp}\n- UA `ClaudeTokenMonitor/{version}`, anthropic-beta oauth-2025-04-20: **HTTP {status}**\n")
    f.write(f"- Retry-After: {headers.get('Retry-After')}\n- top-level shape: {shape}\n- limits[] (kind, group, display_name): {kinds}\n")
if status == 200 and parsed is not None:
    try:  # name the fixture after the account's real plan (Claude Code writes planDisplayName)
        acct = json.load(open(os.path.expanduser("~/.claude.json"))).get("oauthAccount") or {}
        plan = re.sub(r"[^a-z0-9]+", "_", (acct.get("planDisplayName") or "unknown").lower()).strip("_") or "unknown"
    except (OSError, ValueError):
        plan = "unknown"
    out = os.path.join(root, "Packages/TokenMonitorCore/Sources/TokenMonitorFixtures/usage", f"live_{plan}.json")
    with open(out, "w") as f:
        json.dump(parsed, f, indent=1)
        f.write("\n")
    size = os.path.getsize(out)
    with open(notes, "a") as f:
        f.write(f"- golden fixture saved: live_{plan}.json ({size} bytes{'; TRIM to <= 2 KB by hand' if size > 2048 else ''})\n")
print("S1 status", status, "| Retry-After", headers.get("Retry-After"), "| shape", shape)
