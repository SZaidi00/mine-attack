class_name WallModel3D
extends RefCounted
## Procedural chained-wall look for StructureProxy3D (plan 16 chains, wall
## cosmetic pass): a masonry post — dark plinth, staggered block courses, an
## overhanging cap with two merlons, the team banner on the camera face and a
## crust of snow — and crenellated rails toward linked neighbors.
##
## Every part is registered through the proxy's _add_body so construction
## alpha, fog memory and damage darkening keep working. Each rail stays ONE
## direct child of the links container (tests and the chain refresh measure
## its mesh length); its sill, merlons and snow ride as children of that rail.

const POST_W := 0.36       # post width as a fraction of CELL (x)
const POST_D := 0.44       # post depth as a fraction of CELL (z)
const POST_H := 0.5
const COURSES := 3
const RAIL_H := 0.24
const RAIL_Y := 0.27
const SNOW := Color(0.86, 0.9, 0.96)


## Builds the post into pivot. cell seeds the per-block shade/offset jitter.
static func build_post(p: Node3D, pivot: Node3D, cell: Vector2i, team: Color, sink: float) -> void:
	var cell_w: float = StructureProxy3D.CELL
	var stone: Color = ArtStyle3D.PALETTE.rock.lightened(0.06)
	var dark: Color = ArtStyle3D.PALETTE.rock_dark.lightened(0.05)
	# Plinth: a wider, darker footing so the post reads as set into the ground.
	p._add_body(ArtStyle3D.make_box(Vector3(cell_w * (POST_W + 0.1), 0.07, cell_w * (POST_D + 0.1)), dark,
		Vector3(0.0, 0.035 + sink, 0.0)), dark, pivot)
	# Core: keeps the silhouette solid between the courses.
	p._add_body(ArtStyle3D.make_box(Vector3(cell_w * POST_W * 0.92, POST_H, cell_w * POST_D * 0.92), stone.darkened(0.12),
		Vector3(0.0, POST_H * 0.5 + sink, 0.0)), stone, pivot)
	if ArtStyle3D.detail_enabled():
		# Staggered courses: each block band is a touch proud of the core with
		# its own shade and sideways nudge, so the post reads as laid stone.
		var course_h: float = (POST_H - 0.1) / float(COURSES)
		for i in range(COURSES):
			var h := ArtStyle3D.cell_hash(cell, 60 + i)
			var shade := stone.darkened(0.02 + h * 0.12)
			var nudge: float = (h - 0.5) * cell_w * 0.03
			p._add_body(ArtStyle3D.make_box(
				Vector3(cell_w * POST_W, course_h * 0.86, cell_w * POST_D),
				shade, Vector3(nudge, 0.08 + course_h * (float(i) + 0.5) + sink, 0.0)), shade, pivot)
	# Cap: overhanging slab with two merlons (crenellation) on top.
	var cap_y: float = POST_H + 0.03 + sink
	p._add_body(ArtStyle3D.make_box(Vector3(cell_w * (POST_W + 0.08), 0.06, cell_w * (POST_D + 0.06)), stone.lightened(0.05),
		Vector3(0.0, cap_y, 0.0)), stone, pivot)
	for side: float in [-1.0, 1.0]:
		p._add_body(ArtStyle3D.make_box(Vector3(cell_w * 0.12, 0.08, cell_w * 0.16), stone,
			Vector3(side * cell_w * 0.11, cap_y + 0.07, 0.0)), stone, pivot)
	# Team banner on the camera-facing side (+z), under the cap.
	p._add_body(ArtStyle3D.make_box(Vector3(cell_w * 0.2, 0.2, 0.01), team,
		Vector3(0.0, cap_y - 0.14, cell_w * POST_D * 0.5 + 0.006)), team, pivot)
	# A brass-dark banner rod keeps the cloth from floating.
	var rod := ArtStyle3D.PALETTE.wood_dark
	p._add_body(ArtStyle3D.make_box(Vector3(cell_w * 0.24, 0.015, 0.02), rod,
		Vector3(0.0, cap_y - 0.035, cell_w * POST_D * 0.5 + 0.01)), rod, pivot)
	if ArtStyle3D.detail_enabled():
		# Snow crust on the cap between the merlons.
		p._add_body(ArtStyle3D.make_box(Vector3(cell_w * 0.12, 0.02, cell_w * (POST_D + 0.02)), MapTheme3D.cover(SNOW),
			Vector3(0.0, cap_y + 0.04, 0.0)), MapTheme3D.cover(SNOW), pivot)


## One rail toward a side. axis_x: true for left/right, false for up/down.
## dir: -1/+1 along that axis. Returns the rail mesh (the links container's
## direct child); detail parts hang off it in rail-local space.
static func build_rail(p: Node3D, links: Node3D, axis_x: bool, dir: float, length: float,
		post_edge: float, cell: Vector2i) -> MeshInstance3D:
	var cell_w: float = StructureProxy3D.CELL
	var stone: Color = ArtStyle3D.PALETTE.rock.lightened(0.02)
	var depth: float = cell_w * 0.16
	var center: float = dir * (post_edge + length * 0.5)
	var size := Vector3(length, RAIL_H, depth) if axis_x else Vector3(depth, RAIL_H, length)
	var pos := Vector3(center, RAIL_Y, 0.0) if axis_x else Vector3(0.0, RAIL_Y, center)
	var rail := p._add_body(ArtStyle3D.make_box(size, stone, pos), stone, links) as MeshInstance3D
	# Sill: a wider dark course along the foot of the rail.
	var dark: Color = ArtStyle3D.PALETTE.rock_dark.lightened(0.05)
	var sill := Vector3(length, 0.06, depth * 1.5) if axis_x else Vector3(depth * 1.5, 0.06, length)
	p._add_body(ArtStyle3D.make_box(sill, dark, Vector3(0.0, -RAIL_Y + 0.03, 0.0)), dark, rail)
	if not ArtStyle3D.detail_enabled():
		return rail
	# Crenellation: merlons spaced along the rail top, seeded per cell so a
	# run of walls doesn't stamp an identical pattern.
	var merlons: int = maxi(1, int(round(length / (cell_w * 0.14))))
	var step: float = length / float(merlons)
	for i in range(merlons):
		var along: float = -length * 0.5 + step * (float(i) + 0.5)
		var h := ArtStyle3D.cell_hash(cell, 90 + i + (0 if axis_x else 20) + (0 if dir < 0.0 else 40))
		var m_size := Vector3(step * 0.55, 0.06 + h * 0.02, depth) if axis_x else Vector3(depth, 0.06 + h * 0.02, step * 0.55)
		var m_pos := Vector3(along, RAIL_H * 0.5 + 0.03, 0.0) if axis_x else Vector3(0.0, RAIL_H * 0.5 + 0.03, along)
		var shade := stone.darkened(h * 0.1)
		p._add_body(ArtStyle3D.make_box(m_size, shade, m_pos), shade, rail)
	# Snow line along the rail top.
	var snow := Vector3(length, 0.015, depth * 0.9) if axis_x else Vector3(depth * 0.9, 0.015, length)
	p._add_body(ArtStyle3D.make_box(snow, MapTheme3D.cover(SNOW), Vector3(0.0, RAIL_H * 0.5 + 0.008, 0.0)), MapTheme3D.cover(SNOW), rail)
	return rail


## A tiny brazier on the cap: a dark iron bowl with an ember core and a
## really small warm OmniLight (about the wall cell and its neighbors,
## matching Constants.VISION_WALL). Returned so the proxy can hide it while
## the wall is unbuilt or only remembered. Potato keeps the ember, no light.
static func build_brazier(pivot: Node3D, sink: float) -> Node3D:
	var cell_w: float = StructureProxy3D.CELL
	var cap_y: float = POST_H + 0.03 + sink
	var root := Node3D.new()
	root.name = "WallBrazier"
	pivot.add_child(root)
	var bowl := ArtStyle3D.make_box(Vector3(cell_w * 0.1, 0.04, cell_w * 0.1),
		ArtStyle3D.PALETTE.rock_dark.darkened(0.3), Vector3(0.0, cap_y + 0.06, 0.0))
	bowl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(bowl)
	var ember := ArtStyle3D.make_box(Vector3(cell_w * 0.07, 0.025, cell_w * 0.07),
		ArtStyle3D.PALETTE.lamp_warm, Vector3(0.0, cap_y + 0.09, 0.0))
	ember.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ember.set_material_override(ArtStyle3D.get_material(ArtStyle3D.PALETTE.lamp_warm,
		ArtStyle3D.PALETTE.lamp_warm, 1.1))
	root.add_child(ember)
	var light: OmniLight3D = FxKit3D.make_light(ArtStyle3D.PALETTE.lamp_warm, 0.55,
		cell_w * (Constants.VISION_WALL + 0.6))
	if light != null:
		light.name = "WallLight"
		light.omni_attenuation = 2.0
		light.position = Vector3(0.0, cap_y + 0.22, 0.0)
		root.add_child(light)
	return root
