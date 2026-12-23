class_name LumberCampModel3D
extends RefCounted

## Lumber camp: an open shed with a snow-capped pitched roof, a log pile in
## front of it and a chopping block. Procedural on every quality tier; the
## parts register with the proxy, so fog, construction and team tint apply.

const CELL: float = StructureProxy3D.CELL


static func build(p: StructureProxy3D, team: GameManager.Team) -> void:
	var wood: Color = ArtStyle3D.PALETTE["wood"]
	var wood_dark: Color = ArtStyle3D.PALETTE["wood_dark"]
	var snow := Color(0.9, 0.94, 0.98)
	var banner: Color = ArtStyle3D.team_color(team)
	var cut := Color(0.85, 0.68, 0.45)
	var w: float = CELL * 1.5
	var d: float = CELL * 0.95
	# Posts, back wall, floor.
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_box(p, Vector3(0.035, 0.34, 0.035), wood_dark, Vector3(sx * (w * 0.5 - 0.03), 0.17, sz * (d * 0.5 - 0.03) - 0.05))
	_box(p, Vector3(w - 0.04, 0.26, 0.025), wood, Vector3(0.0, 0.14, -d * 0.5 - 0.02))
	_box(p, Vector3(w, 0.03, d), wood_dark, Vector3(0.0, 0.015, -0.05))
	# Pitched roof, ridge along x.
	for side: float in [-1.0, 1.0]:
		var plank := _box(p, Vector3(w + 0.08, 0.025, d * 0.66), wood, Vector3(0.0, 0.4, -0.05 + side * d * 0.27))
		plank.rotation.x = side * 0.5
		var cap := _box(p, Vector3(w + 0.05, 0.022, d * 0.6), snow, Vector3(0.0, 0.424, -0.05 + side * d * 0.265))
		cap.rotation.x = side * 0.5
	# Team pennant on the ridge.
	_box(p, Vector3(0.014, 0.2, 0.014), wood_dark, Vector3(w * 0.5, 0.53, -0.05))
	_box(p, Vector3(0.1, 0.065, 0.01), banner, Vector3(w * 0.5 - 0.055, 0.59, -0.05))
	# Log pile: 3 + 2 + 1, cut ends facing the front.
	var r: float = 0.042
	for row in range(3):
		for i in range(3 - row):
			var at := Vector3(-0.09 + (i + row * 0.5) * r * 2.05, r + row * r * 1.75 + 0.03, 0.02)
			var log := _cyl(p, r, 0.24, wood, at)
			log.rotation.x = PI * 0.5
			var face := _cyl(p, r * 0.82, 0.245, cut, at)
			face.rotation.x = PI * 0.5
	# Chopping block with an axe in it.
	_cyl(p, 0.055, 0.08, wood_dark, Vector3(0.17, 0.04, d * 0.5 + 0.06))
	_cyl(p, 0.05, 0.084, cut, Vector3(0.17, 0.041, d * 0.5 + 0.06))
	var handle := _cyl(p, 0.009, 0.16, wood, Vector3(0.2, 0.15, d * 0.5 + 0.06))
	handle.rotation.z = -0.5
	_box(p, Vector3(0.05, 0.03, 0.014), ArtStyle3D.PALETTE["steel"], Vector3(0.168, 0.095, d * 0.5 + 0.06))


static func _box(p: StructureProxy3D, size: Vector3, color: Color, at: Vector3) -> MeshInstance3D:
	return p._add_body(ArtStyle3D.make_box(size, color, at), color)


static func _cyl(p: StructureProxy3D, radius: float, height: float, color: Color, at: Vector3) -> MeshInstance3D:
	return p._add_body(ArtStyle3D.make_cylinder(radius, height, color, 8, at), color)
