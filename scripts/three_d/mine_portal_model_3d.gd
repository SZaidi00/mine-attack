## Procedural mine-entry portal for StructureProxy3D (surface only): a
## timbered portal leaning back toward the RTS camera in a faceted rock mound
## with a (themed) snow crown, a team nameboard on the lintel, track rails,
## and — on detail presets — an ore cart and a caged portal lamp. Parts go
## through the proxy's _add_body so construction/fog/damage tints apply.
class_name MinePortalModel3D
extends RefCounted

## The portal leans back so its dark mouth faces the 55-degree RTS camera.
const PORTAL_LEAN: float = 0.5
const PORTAL_FOOT := Vector3(0.0, 0.0, 0.2)


static func build(p: Node3D, team_id: int) -> void:
	var wood: Color = ArtStyle3D.PALETTE.wood
	var wood_dark: Color = ArtStyle3D.PALETTE.wood_dark
	var rock: Color = ArtStyle3D.PALETTE.steel
	var snow: Color = MapTheme3D.cover(ArtStyle3D.PALETTE.snow_shadow.lerp(ArtStyle3D.PALETTE.snow, 0.35))
	var team := ArtStyle3D.team_color(team_id)

	# Rock outcrop behind the mouth, with snow lying on its crown.
	p._add_body(_make_outcrop(1.0, 0.0), rock)
	p._add_body(_make_outcrop(0.66, 0.05), snow)
	for boulder: Vector3 in [Vector3(-0.42, 0.11, 0.2), Vector3(0.44, 0.09, 0.16), Vector3(0.36, 0.06, 0.34)]:
		var stone := ArtStyle3D.make_cylinder(boulder.y * 1.5, boulder.y * 1.5, rock, 5,
			Vector3(boulder.x, boulder.y * 0.6, boulder.z))
		(stone.mesh as CylinderMesh).top_radius = boulder.y * 0.6
		stone.rotation = Vector3(0.2, boulder.x * 9.0, 0.15)
		p._add_body(stone, rock.darkened(0.12))

	# Everything on the portal plane shares the leaning frame.
	var frame := Node3D.new()
	frame.name = "PortalFrame"
	frame.position = PORTAL_FOOT
	frame.rotation.x = -PORTAL_LEAN
	p.add_child(frame)
	p._add_body(ArtStyle3D.make_box(Vector3(0.36, 0.46, 0.03), Color.BLACK,
		Vector3(0.0, 0.23, -0.01)), Color("#06080C"), frame)
	for side: float in [-1.0, 1.0]:
		p._add_body(ArtStyle3D.make_box(Vector3(0.075, 0.52, 0.09), wood, Vector3(side * 0.2, 0.25, 0.03)), wood, frame)
		# Second timber set, receding into the dark.
		p._add_body(ArtStyle3D.make_box(Vector3(0.035, 0.38, 0.02), wood_dark, Vector3(side * 0.125, 0.19, 0.012)), wood_dark, frame)
		# Diagonal knee braces.
		var brace := ArtStyle3D.make_box(Vector3(0.035, 0.17, 0.045), wood_dark, Vector3(side * 0.13, 0.42, 0.03))
		brace.rotation.z = -side * 0.8
		p._add_body(brace, wood_dark, frame)
	p._add_body(ArtStyle3D.make_box(Vector3(0.25, 0.03, 0.02), wood_dark, Vector3(0.0, 0.37, 0.012)), wood_dark, frame)
	p._add_body(ArtStyle3D.make_box(Vector3(0.58, 0.09, 0.11), wood, Vector3(0.0, 0.52, 0.035)), wood, frame)
	p._add_body(ArtStyle3D.make_box(Vector3(0.54, 0.035, 0.1), snow, Vector3(0.0, 0.575, 0.03)), snow, frame)
	# Team nameboard across the lintel, the ownership read at any zoom.
	p._add_body(ArtStyle3D.make_box(Vector3(0.26, 0.075, 0.03), team, Vector3(0.0, 0.52, 0.1)), team, frame)

	_build_portal_rails(p, wood_dark)
	if ArtStyle3D.detail_enabled():
		_build_minecart(p, Vector3(0.0, 0.0, 0.5))
		_build_portal_lamp(p, Vector3(0.3, 0.0, 0.3))


static func _build_portal_rails(p: Node3D, wood_dark: Color) -> void:
	for i in range(5):
		p._add_body(ArtStyle3D.make_box(Vector3(0.24, 0.02, 0.035), wood_dark,
			Vector3(0.0, 0.012, 0.22 + i * 0.1)), wood_dark)
	for side: float in [-1.0, 1.0]:
		p._add_body(ArtStyle3D.make_box(Vector3(0.018, 0.025, 0.5), ArtStyle3D.PALETTE.steel,
			Vector3(side * 0.075, 0.032, 0.42)), ArtStyle3D.PALETTE.steel)


static func _build_minecart(p: Node3D, at: Vector3) -> void:
	var steel: Color = ArtStyle3D.PALETTE.steel
	var coal: Color = ArtStyle3D.PALETTE.coal
	var ore: Color = ArtStyle3D.PALETTE.ore_bright
	p._add_body(ArtStyle3D.make_box(Vector3(0.17, 0.1, 0.22), steel, at + Vector3(0.0, 0.12, 0.0)), steel.darkened(0.25))
	p._add_body(ArtStyle3D.make_box(Vector3(0.19, 0.022, 0.24), steel, at + Vector3(0.0, 0.175, 0.0)), steel)
	for x: float in [-1.0, 1.0]:
		for z: float in [-1.0, 1.0]:
			var wheel := ArtStyle3D.make_cylinder(0.034, 0.02, coal, 8, at + Vector3(x * 0.08, 0.055, z * 0.065))
			wheel.rotation.z = PI * 0.5
			p._add_body(wheel, coal)
	# Heaped ore.
	for i in range(5):
		var chunk := ArtStyle3D.make_cone(0.045, 0.07, ore, 5,
			at + Vector3((i % 3 - 1) * 0.045, 0.205, (i / 3) * 0.08 - 0.045))
		chunk.rotation = Vector3(0.3 * (i - 2), i * 1.3, 0.2)
		p._add_body(chunk, ore)


static func _build_portal_lamp(p: Node3D, at: Vector3) -> void:
	var wood_dark: Color = ArtStyle3D.PALETTE.wood_dark
	p._add_body(ArtStyle3D.make_cylinder(0.018, 0.4, wood_dark, 5, at + Vector3(0.0, 0.2, 0.0)), wood_dark)
	var head_at := at + Vector3(0.0, 0.43, 0.0)
	LanternModel3D.build_cage(p, head_at)
	var head := ArtStyle3D.make_box(LanternModel3D.GLASS_SIZE, Color.WHITE, head_at)
	head.name = "PortalLamp"
	head.set_material_override(StructureProxy3D._lantern_head_material(true))
	p.add_child(head)
	var light := OmniLight3D.new()
	light.name = "PortalLight"
	light.light_color = ArtStyle3D.PALETTE.lamp_warm
	light.light_energy = 0.35
	light.omni_range = 1.1
	light.position = at + Vector3(-0.08, 0.42, 0.08)
	p.add_child(light)
	var halo := LanternModel3D.make_halo(ArtStyle3D.PALETTE.lamp_warm, 0.2, 0.45)
	halo.position = head_at
	p.add_child(halo)


## Faceted half-dome of rock; `reach` trims it to the crown for the snow cap.
static func _make_outcrop(reach: float, lift: float) -> MeshInstance3D:
	const RINGS := 5
	const SIDES := 11
	var rings: Array[PackedVector3Array] = []
	for ring in range(RINGS + 1):
		var r := reach * ring / RINGS
		var line := PackedVector3Array()
		for side in range(SIDES):
			var id := Vector2i(side, roundi(r * 10.0))
			var angle := TAU * (side + (ArtStyle3D.cell_hash(id, 941) - 0.5) * 0.5) / SIDES
			var wobble := 1.0 + (ArtStyle3D.cell_hash(id, 942) - 0.5) * 0.2 * r
			var rough := 1.0 if ring == 0 else 0.93 + 0.14 * ArtStyle3D.cell_hash(id, 943)
			var height := 0.56 * pow(maxf(0.0, 1.0 - r * r), 0.7) * rough
			var y := height + lift * (1.0 - r * 0.6)
			# The rock stops short of the leaning portal plane, so nothing
			# grows through the mouth.
			var front := PORTAL_FOOT.z - 0.06 + lift * 0.6 - y * tan(PORTAL_LEAN)
			line.append(Vector3(cos(angle) * r * wobble * 0.5, y, minf(sin(angle) * r * wobble * 0.42 - 0.2, front)))
		rings.append(line)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	for ring in range(RINGS):
		for side in range(SIDES):
			var next := (side + 1) % SIDES
			for v: Vector3 in [rings[ring][side], rings[ring + 1][side], rings[ring + 1][next],
					rings[ring][side], rings[ring + 1][next], rings[ring][next]]:
				st.add_vertex(v)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	return mi
