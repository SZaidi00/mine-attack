#!/bin/bash
# Refresh Godot's import + class_name cache (.godot/) without opening the editor.
# Running tests or exports right after pulling a commit that adds a class_name
# script otherwise fails with a flood of "Identifier X not declared" errors:
# only an editor/import pass registers new global classes.
# Usage: GODOT=/path/to/Godot tools/import_project.sh
set -uo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

echo "==> Refreshing Godot's import and script-class cache"
# A second pass covers errors that only came from the cache being out of date.
for _attempt in 1 2; do
	status=0
	"$GODOT" --headless --path . --import </dev/null >"$log" 2>&1 || status=$?
	if [ "$status" -eq 0 ] && ! grep -aq 'SCRIPT ERROR' "$log"; then
		exit 0
	fi
done

echo "error: Godot import failed (exit $status). First errors:" >&2
grep -a -A2 'ERROR' "$log" | head -30 >&2
exit 1
