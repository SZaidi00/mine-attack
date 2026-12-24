extends Node2D

const DEFAULT_MAP: MapDefinition = preload("res://scripts/resources/maps/default.tres")
const LEGACY_MAP: MapDefinition = preload("res://scripts/resources/maps/legacy.tres")

## How the scene names each side's nodes.
const SIDE_NAMES: Array[String] = ["Player", "Enemy", "Third", "Fourth"]

# The authored wide board; a derived scene may override the export, and the
# "wide" request keeps it. Only an explicit "legacy" launch intent swaps in
# the main-style 81x1 resource.
@export var map_definition: MapDefinition = preload("res://scripts/resources/maps/default.tres")


func _enter_tree() -> void:
	# Play Mode picks the world profile before anything initializes: the main
	# menu / capture driver set GameManager.world_profile_request before the
	# scene loaded. The profile must be applied here — before any child
	# _ready — because grid generation, fog maps, A*, and camera bookmarks all
	# read the GridWorld bounds statics.
	if GameManager.world_profile_request == "legacy":
		map_definition = LEGACY_MAP
	if map_definition == null:
		map_definition = DEFAULT_MAP
	if GameManager.world_profile_request == "round":
		map_definition = GameManager.round_map_request if GameManager.round_map_request != null \
			else RoundMap.roll(_resolve_seed(), GameManager.teams.size())
	elif GameManager.random_layout_request and GameManager.world_profile_request != "legacy":
		# Random HQ / mine placement per side, rolled from the map seed so a
		# pinned seed replays the same layout.
		map_definition = map_definition.randomized(_resolve_seed() * 31 + 17)
	GridWorld.apply_world_profile(map_definition)
	var camera := get_node_or_null("Camera2D") as Camera2D
	if camera != null:
		camera.position = map_definition.camera_start
	# Buildings keep their cell-corner origin; mine entries honor the profile
	# (cell-centered on the surface band for wide, corner-origin row-0 cells
	# for the legacy main layout).
	for team in GameManager.teams.slice(2):
		_add_side(team)
	# Only sides nobody plays get a commander, and a replica has none at all.
	if GameManager.is_replica or not GameManager.is_ai_team(GameManager.Team.ENEMY):
		var commander: Node = $AIController
		remove_child(commander)
		commander.queue_free()
	for team in GameManager.teams:
		var side: String = SIDE_NAMES[team]
		_place_layout_node("World/%sBuilding" % side, map_definition.keep_cell(team), false)
		_place_layout_node("World/%sMineEntry" % side, map_definition.mine_cell(team), map_definition.mine_entries_centered)


## The seed the map is built from. Resolved now (GridWorld would roll it in its
## _ready otherwise) so layout and ground agree.
func _resolve_seed() -> int:
	if GameManager.map_seed < 0:
		if Constants.DEBUG and Constants.DEBUG_SEED >= 0:
			return Constants.DEBUG_SEED
		GameManager.map_seed = randi()
	return GameManager.map_seed


## The scene holds two sides; every further one brings its own keep, mine
## entrance and commander.
func _add_side(team: GameManager.Team) -> void:
	var keep: Node2D = preload("res://scenes/building.tscn").instantiate()
	keep.name = SIDE_NAMES[team] + "Building"
	keep.team = team
	$World.add_child(keep)
	var entry: Node2D = preload("res://scenes/mine_entry.tscn").instantiate()
	entry.name = SIDE_NAMES[team] + "MineEntry"
	entry.team = team
	$World.add_child(entry)
	if GameManager.is_ai_team(team) and not GameManager.is_replica:
		var commander := AIController.new()
		commander.name = SIDE_NAMES[team] + "Commander"
		commander.team = team
		$PlayerController.add_sibling.call_deferred(commander)


func _ready() -> void:
	# Endless mode: the director holds the AI's aggression through the grace
	# period, then spawns the endless waves (see endless_director.gd).
	if GameManager.endless_mode and get_node_or_null("EndlessDirector") == null:
		var director := EndlessDirector.new()
		director.name = "EndlessDirector"
		add_child(director)
	# First-person mode: a second commander for the player's side, the war
	# clock, and the player's own body on the field.
	if GameManager.first_person_mode and get_node_or_null("FirstPersonDirector") == null:
		var fp := FirstPersonDirector.new()
		fp.name = "FirstPersonDirector"
		add_child(fp)
	Net.match_scene_ready()


func _place_layout_node(node_path: String, cell: Vector2i, centered: bool) -> void:
	var node := get_node(node_path) as Node2D
	var offset := Vector2(0.5, 0.5) if centered else Vector2.ZERO
	node.position = (Vector2(cell) + offset) * GridWorld.CELL_SIZE
