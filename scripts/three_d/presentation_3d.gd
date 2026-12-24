## 3D rework Phase 1 (roadmap/3d-rework/phase-1-selection-and-combat-feedback--k3.md).
##
## Shared detection + conversion helpers for sim-side feedback spawn points
## (order markers, damage popups, placement discs): when the 3D shell
## (scenes/main_3d.tscn) is the running scene, those spawn points branch to
## their 3D equivalents; standalone main.tscn (and the GUT suite, which
## adopts the sim as current_scene) keeps the original 2D path untouched.
## Pure presentation — these helpers only read scene-tree state.
class_name Presentation3D
extends RefCounted

## 3D units per 2D pixel (same constant as main_3d.gd / unit_proxy_3d.gd).
const WORLD_SCALE: float = 0.01
## Flat feedback (rings, markers, discs) hovers this far above the terrain:
## past the sculpted surface bumps (up to ~0.04) so plain depth testing never
## clips it, and still hugging the flat underground floor.
const GROUND_LIFT: float = 0.05
## Height of undug underground rock above the tunnel floors (which stay at 0,
## where every underground unit stands). Terrain3D extrudes the blocks; decals
## that mark solid cells must sit above this.
const ROCK_HEIGHT: float = 0.22
## Height actually drawn. First-person mode raises it over the player's head
## (Constants.FP_ROCK_HEIGHT) and closes the tunnels with a ceiling; main_3d
## sets both before anything is built.
static var rock_height: float = ROCK_HEIGHT
static var first_person: bool = false


static func set_first_person(on: bool) -> void:
	first_person = on
	rock_height = Constants.FP_ROCK_HEIGHT if on else ROCK_HEIGHT


## Resolution cache: shell()/terrain()/effects_parent() used to re-walk the
## scene tree (has_node + get_node_or_null string lookups) on EVERY call, and
## per-frame callers (selection rings, burn decals, telegraphs) invoke them
## dozens of times a frame. The shell rig is static for a scene's lifetime,
## so resolve once per current_scene and only re-resolve when the scene
## changes (Play Again / Quit to Menu / test harness scene swaps).
static var _cached_scene: Node = null
static var _shell: Node3D = null
static var _terrain: Node = null
static var _effects_parent: Node3D = null
static var _camera: Camera3D = null


## Perf pass: unscaled (real) seconds for a frame's game-time delta.
## Presentation refresh cadences (terrain/fog re-mesh timers) must track real
## time: at 10x game speed a "every 5 s" sweep would otherwise fire every
## half real second and re-mesh the board nearly every frame. 0 while paused
## (time_scale 0), so nothing refreshes during a pause.
static func real_delta(delta: float) -> float:
	var scale := Engine.time_scale
	return delta / scale if scale > 0.0 else 0.0

## The live 3D shell when it runs the show, else null. Detection mirrors how
## the shell itself is identified: the current scene is a Node3D hosting the
## World3D presentation rig (never true for the 2D main.tscn). A null tree
## (nodes inspected outside the scene tree, as GUT does) reads as no shell.
static func shell(tree: SceneTree) -> Node3D:
	if tree == null:
		return null
	var cs: Node = tree.current_scene
	if cs == _cached_scene and (cs == null or is_instance_valid(cs)):
		return _shell
	# New current scene: drop everything resolved against the old one.
	_cached_scene = cs
	_shell = null
	_terrain = null
	_effects_parent = null
	_camera = null
	if cs is Node3D and cs.has_node("World3D"):
		_shell = cs as Node3D
	return _shell


## World-space parent for transient 3D feedback (order markers, popups).
static func effects_parent(tree: SceneTree) -> Node3D:
	var s: Node3D = shell(tree)
	if s == null:
		return null
	if _effects_parent != null and is_instance_valid(_effects_parent):
		return _effects_parent
	_effects_parent = s.get_node_or_null("World3D/Effects3D") as Node3D
	return _effects_parent


## The shell's terrain node (duck-typed: it answers world_height_at), else
## null. Ground-projected feedback (rings, markers, decals) rides the R3
## dune field through this so nothing floats over dips or sinks under crests.
static func terrain(tree: SceneTree) -> Node:
	var s: Node3D = shell(tree)
	if s == null:
		return null
	if _terrain != null and is_instance_valid(_terrain):
		return _terrain
	_terrain = s.get_node_or_null("World3D/Terrain3D")
	return _terrain


## Ground height in world units at a world XZ position (0 when the shell or
## its terrain isn't up — standalone 2D runs and tests stay flat).
static func ground_height(tree: SceneTree, world_x: float, world_z: float) -> float:
	var t := terrain(tree)
	if t == null:
		return 0.0
	return float(t.call("world_height_at", world_x, world_z))


static func to_3d(pos2d: Vector2, y: float = 0.0) -> Vector3:
	return Vector3(pos2d.x * WORLD_SCALE, y, pos2d.y * WORLD_SCALE)


## The shell's rig camera (CameraRig/Camera3D), else null. Cached like the
## terrain: the rig is static for a scene's lifetime.
static func rig_camera(tree: SceneTree) -> Camera3D:
	var s: Node3D = shell(tree)
	if s == null:
		return null
	if _camera != null and is_instance_valid(_camera):
		return _camera
	_camera = s.get_node_or_null("CameraRig/Camera3D") as Camera3D
	return _camera


## Project a 2D sim world point to screen pixels through the rig camera — the
## exact inverse of the shell branch in player_commands._screen_to_world, so
## drag-box selection tests screen-space inclusion against the same projection
## the player's eyes see. `height_2d` lifts the point above the dune ground in
## 2D pixels (a flying unit's combat body rides its flight altitude, mirroring
## how unit_proxy_3d.gd lifts the model from the ground-snapped base). Returns
## Vector2.INF when there is no shell or the point is behind the camera, so
## rect tests read it as outside — never a crash.
static func screen_position(tree: SceneTree, world2d: Vector2, height_2d: float = 0.0) -> Vector2:
	var cam: Camera3D = rig_camera(tree)
	if cam == null:
		return Vector2.INF
	var ground := ground_height(tree, world2d.x * WORLD_SCALE, world2d.y * WORLD_SCALE)
	var p3 := Vector3(world2d.x * WORLD_SCALE, ground + height_2d * WORLD_SCALE, world2d.y * WORLD_SCALE)
	if cam.is_position_behind(p3):
		return Vector2.INF
	return cam.unproject_position(p3)
