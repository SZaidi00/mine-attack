class_name ValleyMask
extends RefCounted
## The mountain valley's outline: which surface cells along the back and both
## sides of the band are mountain (impassable, unbuildable, drawn as the foot
## of the surrounding range in 3D). The outline is irregular and seeded from
## the map seed, so the playable area is never a plain rectangle and changes
## from map to map. The front edge (row 0, above the mines) stays straight.
## Pure and deterministic: GridMapGeneration writes the cells, Backdrop3D
## shapes the mountains from the same set, tests can call it directly.

## Mountain rows eaten into the back of the band, per column.
const REAR_MIN := 1
const REAR_MAX := 6
## Mountain columns eaten into each side of the band, per row.
const SIDE_MIN := 1
const SIDE_MAX := 7
## The two back corners round off into the range along an ellipse this wide
## (columns) and deep (rows).
const CORNER_COLS := 10
const CORNER_ROWS := 8
## Spacing of the random control points the outline is interpolated through.
const PROFILE_STEP := 5
## Bands shorter than this (the legacy 1-row board) get no mountains.
const MIN_ROWS := 12


## Mountain cells (Vector2i -> true) for a band spanning x_min..x_max and rows
## top..0.
static func build(seed_value: int, x_min: int, x_max: int, top: int) -> Dictionary:
	var out := {}
	if 1 - top < MIN_ROWS:
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var cols := x_max - x_min + 1
	var rows := 1 - top
	var rear := _profile(rng, cols, REAR_MIN, REAR_MAX)
	var left := _profile(rng, rows, SIDE_MIN, SIDE_MAX)
	var right := _profile(rng, rows, SIDE_MIN, SIDE_MAX)
	for ix in range(cols):
		for iy in range(rows):
			var from_left := ix
			var from_right := cols - 1 - ix
			var mountain := iy < rear[ix] or from_left < left[iy] or from_right < right[iy]
			if not mountain:
				var side := mini(from_left, from_right)
				var ex := float(side) / CORNER_COLS
				var ey := float(iy) / CORNER_ROWS
				mountain = ex * ex + ey * ey < 1.0
			if mountain:
				out[Vector2i(x_min + ix, top + iy)] = true
	return out


## Smooth random depths in [lo, hi] for `count` positions.
static func _profile(rng: RandomNumberGenerator, count: int, lo: int, hi: int) -> PackedInt32Array:
	var knots: Array[float] = []
	for _i in range(count / PROFILE_STEP + 2):
		knots.append(rng.randf())
	var out := PackedInt32Array()
	out.resize(count)
	for i in range(count):
		var k := i / PROFILE_STEP
		var t := float(i % PROFILE_STEP) / PROFILE_STEP
		t = t * t * (3.0 - 2.0 * t)
		out[i] = lo + roundi(lerpf(knots[k], knots[k + 1], t) * (hi - lo))
	return out
