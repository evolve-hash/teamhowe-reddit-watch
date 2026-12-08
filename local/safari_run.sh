#!/bin/bash
# One Safari cycle: read reddit in Safari -> score -> rebuild -> publish.
#
# Reddit switched off its RSS feeds on 17 Nov 2026 and old.reddit.com now shows
# a sign-in wall, so the GitHub schedule can no longer reach anything. This
# reads the same /new pages in a signed-in Safari on this Mac instead, then
# hands the result to the normal pipeline (local/run_local.sh).
#
#   ./local/safari_run.sh            normal run (only between 7:00 and 22:00)
#   ./local/safari_run.sh --now      run now, no waiting, any hour
#
# Scheduled by local/safari_install.sh (once an hour, with a random delay).

set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

NOW_FLAG="${1:-}"
HOUR=$((10#$(date +%H)))
if [ "$NOW_FLAG" != "--now" ] && [ "$NOW_FLAG" != "--search" ]; then
  if [ "$HOUR" -lt 7 ] || [ "$HOUR" -ge 22 ]; then
    echo "$(date '+%F %T') outside 7:00-22:00, skipping"
    exit 0
  fi
  # Random start within ten minutes, so the visits never land on the same minute.
  sleep $((RANDOM % 600))
fi

PY="$(command -v python3 || true)"
[ -z "$PY" ] && { echo "python3 not found. Run: xcode-select --install" >&2; exit 1; }

SUBS="$("$PY" -c 'import json;c=json.load(open("config.json"));print(" ".join((e["name"] if isinstance(e,dict) else e) for e in c["subreddits"]))')"
TMP="$(mktemp -d /tmp/redditwatch.XXXXXX)"

# Once a day, also search the San Francisco subreddits for buy/sell/lease
# questions that already scrolled off /new. Terms and subreddits: config.json
# "safari_search". Kept to once a day to keep the number of visits low.
TODAY="$(date +%F)"
if [ "$(cat local/.last_search 2>/dev/null)" != "$TODAY" ] || [ "${NOW_FLAG}" = "--search" ]; then
  SEARCHES="$("$PY" -c 'import json;c=json.load(open("config.json")).get("safari_search",{});print(" ".join("q:%s:%s"%(s,t.replace(" ","_")) for s in c.get("subreddits",[]) for t in c.get("terms",[])))')"
  [ -n "$SEARCHES" ] && echo "$TODAY" > local/.last_search
else
  SEARCHES=""
fi

mkdir -p logs
echo "$(date '+%F %T') reading in Safari: $SUBS" | tee -a logs/watch.log

# shellcheck disable=SC2086
if ! osascript local/safari_fetch.applescript "$TMP" $SUBS $SEARCHES >>logs/watch.log 2>&1; then
  echo "Safari step failed - see logs/watch.log. Is Develop > 'Allow JavaScript from Apple Events' on?" | tee -a logs/watch.log >&2
fi

"$PY" - "$TMP" <<'EOF' | tee -a logs/watch.log
import glob, json, os, sys, time
tmp = sys.argv[1]
snapshot = {"fetched_at": int(time.time()), "subreddits": {}, "reached": [], "problems": {}}
for path in sorted(glob.glob(os.path.join(tmp, "*.json"))):
    name = os.path.basename(path)[:-5]
    found_via = None
    if "__search__" in name:
        name, found_via = name.split("__search__", 1)
        found_via = found_via.replace("-", " ")
    try:
        page = json.load(open(path, encoding="utf-8"))
    except Exception as exc:
        snapshot["problems"][name] = "unreadable: %s" % exc
        continue
    posts = page.get("posts") or []
    for post in posts:
        if found_via:
            post["found_via"] = found_via
    if found_via:
        snapshot["subreddits"].setdefault(name, [])
        known = {p.get("id") for p in snapshot["subreddits"][name]}
        snapshot["subreddits"][name].extend(p for p in posts if p.get("id") not in known)
        print("  r/%-22s %3d found searching '%s'" % (name, len(posts), found_via))
        continue
    if page.get("feed") or posts:
        snapshot["reached"].append(name)
    else:
        snapshot["problems"][name] = "no feed on page (title: %s)" % page.get("title")
    snapshot["subreddits"].setdefault(name, [])
    known = {p.get("id") for p in snapshot["subreddits"][name]}
    snapshot["subreddits"][name] = posts + [p for p in snapshot["subreddits"][name] if p.get("id") not in {q.get("id") for q in posts}]
    print("  r/%-22s %3d posts%s" % (name, len(posts), "" if posts or page.get("feed") else "   NO FEED"))
if snapshot["reached"]:
    json.dump(snapshot, open("local/safari_posts.json", "w", encoding="utf-8"))
    print("snapshot saved: %d of %d subreddits reached" % (len(snapshot["reached"]), len(snapshot["subreddits"])))
else:
    print("Safari reached no subreddit; nothing saved (signed out of reddit, or a check page?)")
EOF
rm -rf "$TMP"

# Tell whoever is at this Mac when Safari could not read reddit (signed out,
# a check page, or JavaScript from Apple Events turned off).
if ! grep -q '"reached": \["' local/safari_posts.json 2>/dev/null || \
   [ "$(( $(date +%s) - $(stat -f %m local/safari_posts.json 2>/dev/null || echo 0) ))" -gt 900 ]; then
  osascript -e 'display notification "Safari could not read Reddit. Check you are signed in to Reddit in Safari." with title "Reddit Watch" sound name "Basso"' >/dev/null 2>&1 || true
fi

exec /bin/bash local/run_local.sh
