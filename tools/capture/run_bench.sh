#!/usr/bin/env bash
# Windowed perf bench matrix on a real GPU (macOS / Windows Git Bash / Linux
# desktop). Unlike run_capture.sh (headless Xvfb + software GL, where only
# script times mean anything) this runs the game in a normal window on the
# machine's own GPU, so frame times, GPU time and hitches are real.
#
#   tools/capture/run_bench.sh [OUT_DIR]
#
# round_walk and four_walk are the full load tests: three or four armies of 100
# fight around the crater while a first-person player circles through them.
# four_walk_75 has the four-sided unit limit (75). About 6 in 10 of these units
# are fighters: an army of fighters only is heavier than any of these runs.
# round_play and four_play are the same with you at the controls; they run only
# when named in RUNS.
#
# Environment:
#   GODOT       Godot 4.7+ binary (default: godot on PATH, then the macOS
#               app bundle locations tools/export_all.sh uses)
#   BENCH_SEC   sim-seconds per run (default 30)
#   RUNS        space-separated subset of run names (default: all, below)
#   RESOLUTION  window size (default 1920x1080; on a Retina Mac the window is
#               backed by 2x pixels, which is the point of the Mac runs)
#   GODOT_ARGS  extra engine flags, e.g. "--fullscreen" or
#               "--rendering-driver vulkan" (word-split)
#   BENCH_ARGS  extra capture-driver flags appended to every run, e.g.
#               "--random-layout" (word-split)
#
# Each run prints its BENCH lines into OUT_DIR/<name>.log; the summary table
# at the end lists script time per frame (logic: not hidden by a display that
# caps the frame rate), then avg / p95 / p99 / max frame ms, frames over 33 ms
# (visible stutter), GPU ms and draw calls. Compare two machines or two commits by
# running the same matrix on both.
set -euo pipefail
cd "$(dirname "$0")/../.."

OUT_DIR="${1:-${TMPDIR:-/tmp}/mineattack-bench}"
BENCH_SEC="${BENCH_SEC:-30}"
RESOLUTION="${RESOLUTION:-1920x1080}"
mkdir -p "$OUT_DIR"

if [ -z "${GODOT:-}" ]; then
	for candidate in "$(command -v godot || true)" \
			"$HOME/Downloads/Godot.app/Contents/MacOS/Godot" \
			"/Applications/Godot.app/Contents/MacOS/Godot"; do
		if [ -n "$candidate" ] && [ -x "$candidate" ]; then
			GODOT="$candidate"
			break
		fi
	done
fi
if [ -z "${GODOT:-}" ]; then
	echo "run_bench: no Godot binary found; set GODOT=/path/to/Godot" >&2
	exit 2
fi

# name | stress units per team | speed | quality ("" = saved setting) | shots | extra flag
MATRIX=(
	"idle|0|1.0||"
	"stress|100|1.0||"
	"stress_300|150|1.0||"
	"battle|100|1.0|||--battle"
	"battle_300|150|1.0|||--battle"
	"round_idle|0|1.0|||--round"
	"round_300|150|1.0|||--round"
	"round_battle|100|1.0|||--round --battle"
	"round_walk|100|1.0|||--round --battle --walk"
	"round_play|100|1.0|||--round --battle --play"
	"four_battle|100|1.0|||--four --battle"
	"four_walk|100|1.0|||--four --battle --walk"
	"four_walk_75|75|1.0|||--four --battle --walk"
	"four_play|100|1.0|||--four --battle --play"
	"stress_potato|100|1.0|potato|"
	"stress_standard|100|1.0|standard|"
	"stress_fancy|100|1.0|fancy|"
	"underground|0|1.0||6:underground"
	"tab_toggles|0|1.0||6:surface;10:underground;16:surface;22:underground"
	"stress_2x|100|2.0||"
	"stress_3x|100|3.0||"
	"idle_10x|0|10.0||"
	"stress_10x|100|10.0||"
	"underground_3x|0|3.0||6:underground"
)

"$GODOT" --headless --path . --import >/dev/null 2>&1 || true

for row in "${MATRIX[@]}"; do
	IFS='|' read -r name stress speed quality shots extra <<< "$row"
	if [ -n "${RUNS:-}" ] && [[ " $RUNS " != *" $name "* ]]; then
		continue
	fi
	# Needs someone at the keyboard: only when asked for by name.
	if [ -z "${RUNS:-}" ] && [[ "$name" == *_play ]]; then
		continue
	fi
	# --bench counts sim-seconds; scale it (and the shot times) by the game
	# speed so every run covers the same BENCH_SEC x 60 frames.
	bench="$(awk -v b="$BENCH_SEC" -v s="$speed" 'BEGIN { print b * s }')"
	shots="$(awk -v spec="$shots" -v s="$speed" 'BEGIN {
		n = split(spec, parts, ";"); out = ""
		for (i = 1; i <= n; i++) {
			if (parts[i] == "") continue
			split(parts[i], kv, ":"); rest = substr(parts[i], length(kv[1]) + 1)
			out = out (out == "" ? "" : ";") (kv[1] * s) rest
		}
		print out }')"
	echo "run_bench: $name (${speed}x, $bench sim-s)"
	args=(--out "$OUT_DIR/shots_$name" --shots "$shots" --difficulty 1 --faction arcane
		--seed 777 --speed "$speed" --stress-units "$stress" --bench "$bench")
	if [ -n "$quality" ]; then
		args+=(--quality "$quality")
	fi
	if [ -n "${extra:-}" ]; then
		# shellcheck disable=SC2206  # may hold several flags
		args+=($extra)
	fi
	# shellcheck disable=SC2206  # BENCH_ARGS is intentionally word-split.
	args+=(${BENCH_ARGS:-})
	pace=(--audio-driver Dummy --fixed-fps 60 --disable-vsync)
	if [[ "$name" == *_play ]]; then
		pace=()  # real time, display settings as in the game
	fi
	# --fixed-fps keeps the sim deterministic (sim-seconds == frames/60);
	# --disable-vsync lets frames run as fast as the machine can, so the
	# wall-clock frame times measure real cost rather than the refresh cap.
	# shellcheck disable=SC2086  # GODOT_ARGS is intentionally word-split.
	"$GODOT" --path . ${pace[@]+"${pace[@]}"} \
		--resolution "$RESOLUTION" ${GODOT_ARGS:-} --log-file "$OUT_DIR/$name.log" \
		res://tools/capture/capture_driver.tscn -- "${args[@]}" >/dev/null 2>&1 || true
done

echo
printf "%-18s %-30s %8s %8s %8s %8s %8s %8s %6s %8s %7s %8s %8s\n" run preset logic logic_p95 avg_ms p95 p99 max ">33ms" gpu_ms draws tris_k load_ms
for row in "${MATRIX[@]}"; do
	IFS='|' read -r name _ <<< "$row"
	log="$OUT_DIR/$name.log"
	[ -f "$log" ] || continue
	line="$(grep -m1 "BENCH frames" "$log" || true)"
	if [ -z "$line" ] || [[ "$line" == *"no samples"* ]]; then line=""; fi
	[ -n "$line" ] || { printf "%-18s (no BENCH line — see %s)\n" "$name" "$log"; continue; }
	preset="$(sed -E 's/.*\[([^]]*)\].*/\1/' <<< "$line")"
	avg="$(sed -E 's/.*wall avg ([0-9.]+).*/\1/' <<< "$line")"
	p95="$(sed -E 's/.* p95 ([0-9.]+).*/\1/' <<< "$line")"
	p99="$(sed -E 's/.* p99 ([0-9.]+).*/\1/' <<< "$line")"
	max="$(sed -E 's/.* max ([0-9.]+).*/\1/' <<< "$line")"
	logic="$(sed -E 's/.*logic avg ([0-9.-]+).*/\1/' <<< "$line")"
	logic95="$(sed -E 's/.*slow5 ([0-9.-]+).*/\1/' <<< "$line")"
	slow="$(sed -E 's/.*>33ms ([0-9]+).*/\1/' <<< "$line")"
	gpu="$(sed -E 's/.* gpu ([0-9.]+) ms.*/\1/' <<< "$line")"
	draws="$(sed -E 's/.*draw calls ([0-9]+).*/\1/' <<< "$line")"
	tris="$(sed -E 's/.*tris ([0-9.]+)k.*/\1/' <<< "$line")"
	load="$(grep -m1 "BENCH load:" "$log" | sed -E 's/.*BENCH load: ([0-9.]+) ms.*/\1/' || true)"
	printf "%-18s %-30s %8s %8s %8s %8s %8s %8s %6s %8s %7s %8s %8s\n" "$name" "$preset" "$logic" "$logic95" "$avg" "$p95" "$p99" "$max" "$slow" "$gpu" "$draws" "$tris" "${load:--}"
done
echo
echo "Logs (with per-section script times and hitch lines): $OUT_DIR"
