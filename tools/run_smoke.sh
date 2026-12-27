#!/bin/bash
# Fast smoke subset of the GUT suite (~1-2 min vs ~12 for the full run):
# one or two scripts per subsystem — grid/economy/combat sim, placement, AI,
# the 3D shell and its terrain/fog, UI. Use it while iterating; the full suite
# (tools/run_checks.sh) stays the pre-push gate.
# Usage: tools/run_smoke.sh   (GODOT=/path/to/Godot to override the binary)
set -uo pipefail
cd "$(dirname "$0")/.."

SMOKE=(
	test_grid_world test_economy test_structures test_build_placement_rules
	test_fog_of_war test_world_profile test_ai_strategy test_minimap
	test_3d_port test_3d_terrain_art test_3d_fog test_map_theme
)

GODOT="${GODOT:-godot}"
if ! command -v "$GODOT" >/dev/null 2>&1; then
	echo "error: no Godot binary ($GODOT); set GODOT=/path/to/Godot" >&2
	exit 2
fi

GODOT="$GODOT" ./tools/import_project.sh || exit 1

# -gtest takes a comma list; -gdir is omitted on purpose (it would union with
# -gtest and run everything — see AGENTS.md "GUT filtering").
list=""
for t in "${SMOKE[@]}"; do
	list="${list:+$list,}res://tests/$t.gd"
done
"$GODOT" --headless --path . -s addons/gut/gut_cmdln.gd "-gtest=$list" -gexit
