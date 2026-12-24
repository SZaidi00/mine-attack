## Building spawn point: a persistent gold flag on the terrain marking where
## newly trained units gather (gold for the army, green for miners), with a
## dotted trail from the base while the base is selected. Created only when the main_3d shell runs the
## scene (Presentation3D.effects_parent() non-null); the 2D building sprite
## draws its own flag in _draw otherwise. Presentation only — the sim-side
## state lives on building.gd, which owns the marker's lifetime.
extends Node3D
class_name SpawnPointMarker3D

const RING_RADIUS: float = 0.30
const POLE_HEIGHT: float = 0.55
const POLE_WIDTH: float = 0.025
const TRAIL_STEP: float = 0.28
const TRAIL_DOT: float = 0.045


## Ground-snapped flag at the spawn point. Returns null when no 3D shell runs
## the scene — callers keep their 2D feedback.
static func create(tree: SceneTree, at: Vector2, color: Color, trail_from: Vector2 = Vector2.INF) -> SpawnPointMarker3D:
	var parent: Node3D = Presentation3D.effects_parent(tree)
	if parent == null:
		return null
	var marker := SpawnPointMarker3D.new()
	marker.position = Presentation3D.to_3d(at, Presentation3D.ground_height(tree,
		at.x * Presentation3D.WORLD_SCALE, at.y * Presentation3D.WORLD_SCALE))
	marker.add_child(FlatGeo3D.make_ring(RING_RADIUS, color))
	var pole := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(POLE_WIDTH, POLE_HEIGHT, POLE_WIDTH)
	pole.mesh = box
	pole.position.y = POLE_HEIGHT * 0.5
	pole.set_material_override(FlatGeo3D.material(color))
	marker.add_child(pole)
	var pennant := MeshInstance3D.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(color)
	st.add_vertex(Vector3.ZERO)
	st.add_vertex(Vector3(0.20, -0.055, 0.0))
	st.add_vertex(Vector3(0.0, -0.11, 0.0))
	pennant.mesh = st.commit()
	pennant.position.y = POLE_HEIGHT
	pennant.set_material_override(FlatGeo3D.material(color))
	marker.add_child(pennant)
	parent.add_child(marker)
	if trail_from != Vector2.INF:
		marker._add_trail(tree, trail_from, at, color)
	return marker


## Selection ring around the base (`radius` in sim pixels).
static func create_ring(tree: SceneTree, at: Vector2, radius: float, color: Color) -> Node3D:
	var parent: Node3D = Presentation3D.effects_parent(tree)
	if parent == null:
		return null
	var ring := FlatGeo3D.make_ring(radius * Presentation3D.WORLD_SCALE, color, Presentation3D.GROUND_LIFT, 0.94)
	ring.position += Presentation3D.to_3d(at, Presentation3D.ground_height(tree,
		at.x * Presentation3D.WORLD_SCALE, at.y * Presentation3D.WORLD_SCALE))
	parent.add_child(ring)
	return ring


## Ground-hugging dots, so the trail follows the terrain instead of cutting
## through it.
func _add_trail(tree: SceneTree, from: Vector2, to: Vector2, color: Color) -> void:
	var a := from * Presentation3D.WORLD_SCALE
	var b := to * Presentation3D.WORLD_SCALE
	var count: int = int(a.distance_to(b) / TRAIL_STEP)
	if count < 1:
		return
	var dots := MultiMeshInstance3D.new()
	dots.multimesh = MultiMesh.new()
	dots.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	dots.multimesh.mesh = FlatGeo3D.ring_mesh(0.0)
	dots.multimesh.instance_count = count
	dots.material_override = FlatGeo3D.material(color)
	dots.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in range(count):
		var p: Vector2 = a.lerp(b, float(i) / float(count))
		var y: float = Presentation3D.ground_height(tree, p.x, p.y) + Presentation3D.GROUND_LIFT
		dots.multimesh.set_instance_transform(i, Transform3D(
			Basis.from_scale(Vector3(TRAIL_DOT, 1.0, TRAIL_DOT)), Vector3(p.x, y, p.y) - position))
	add_child(dots)
