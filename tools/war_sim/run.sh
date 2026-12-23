#!/bin/bash
# Play AI-vs-AI first-person matches in parallel and summarize them.
# Usage: tools/war_sim/run.sh "<seeds>" [jobs] [extra war_sim args...]
#   tools/war_sim/run.sh "1 2 3 4 5 6" 3 --difficulty 1
set -uo pipefail
cd "$(dirname "$0")/../.."
read -ra SEEDS <<< "${1:-1 2 3 4 5 6}"; JOBS="${2:-3}"; shift $(( $# > 2 ? 2 : $# ))
OUT="$(mktemp -d)"
for ((j = 0; j < JOBS; j++)); do
	list=""
	for ((i = j; i < ${#SEEDS[@]}; i += JOBS)); do list="${list:+$list,}${SEEDS[$i]}"; done
	[ -z "$list" ] && continue
	XDG_DATA_HOME="$OUT/ud$j" XDG_CONFIG_HOME="$OUT/ud$j" "${GODOT:-godot}" --headless --path . \
		--fixed-fps 30 res://tools/war_sim/war_sim.tscn -- --seeds "$list" "$@" > "$OUT/$j.log" 2>&1 &
done
wait
cat "$OUT"/*.log | grep '^WARSIM' | sed 's/^WARSIM //' | python3 -c '
import json, sys
rows = sorted((json.loads(l) for l in sys.stdin), key=lambda r: r["seed"])
for r in rows:
    print("seed %-4d %-8s %2d:%02d lvl %d hp %s lost %s peak %s mined %s %s/%s %s/%s wall %ds" % (
        r["seed"], "TIMEOUT" if r["timeout"] else r["winner"], r["sec"] // 60, r["sec"] % 60, r["level"], r["hp"],
        r["lost"], r["peak"], r["mined"], *r["factions"], *r["openers"], r["wall_ms"] // 1000))
    c = r.get("career")
    if c:
        print("   player: earned %d (mined %d) kills %d deaths %d structure %d" % (c["earned"], c["mined"], c["kills"], c["deaths"], c["structure"]))
        print("   " + "; ".join("%d:%02d %s" % (t // 60, t % 60, e) for t, e in c["log"] if "=" not in e or "delivered" in e or "bought" in e)[:900])
if rows:
    secs = sorted(r["sec"] for r in rows)
    print("matches %d  friendly %d  enemy %d  timeouts %d  length min %d median %d max %d s" % (
        len(rows), sum(r["winner"] == "friendly" for r in rows), sum(r["winner"] == "enemy" for r in rows),
        sum(r["timeout"] for r in rows), secs[0], secs[len(secs) // 2], secs[-1]))'
echo "script errors: $(cat "$OUT"/*.log | grep -c 'SCRIPT ERROR')  (logs in $OUT)"
