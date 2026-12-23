## Warm practical light for the mine: a steady lamp at the foot of the player's
## shaft plus a small pool of headlamps that follow the player's units
## underground, so every working crew carries its own pool of light through the
## dark. Nearby units share a lamp. Presentation only, reads unit positions.
class_name MineLights3D
extends Node3D

const LAMP_HEIGHT: float = 0.5
const HEADLAMP_RANGE: float = 1.5
const HEADLAMP_ENERGY: float = 0.42
const SHAFT_RANGE: float = 2.1
const SHAFT_ENERGY: float = 0.4
## Units closer than this (world units) to a lit one add no lamp of their own.
const SHARE_DISTANCE: float = 0.55
const FADE_RATE: float = 6.0

var _underground_view := false
var _shaft: OmniLight3D
var _lamps: Array[OmniLight3D] = []


## Lamp budget per preset. The compatibility renderer caps how many omnis can
## touch one mesh, so it always takes the small budget.
static func lamp_budget() -> int:
	match ArtStyle3D.quality:
		ArtStyle3D.Quality.POTATO:
			return 0
		ArtStyle3D.Quality.STANDARD:
			return 5
	return 5 if RenderingServer.get_current_rendering_method() == "gl_compatibility" else 12


func setup(player_entry: Node2D) -> void:
	_shaft = _make_lamp(SHAFT_RANGE, SHAFT_ENERGY)
	_shaft.name = "ShaftLamp"
	_shaft.position = Presentation3D.to_3d(player_entry.call("get_underground_position"), LAMP_HEIGHT)
	visible = _underground_view


func set_underground_view(underground: bool) -> void:
	_underground_view = underground
	visible = underground


func lit_count() -> int:
	var lit := 0
	for lamp in _lamps:
		if lamp.visible:
			lit += 1
	return lit


func _process(delta: float) -> void:
	if not _underground_view:
		return
	var spots := _lamp_spots(lamp_budget())
	while _lamps.size() < spots.size():
		_lamps.append(_make_lamp(HEADLAMP_RANGE, 0.0))
	var blend := 1.0 - exp(-FADE_RATE * delta)
	for i in range(_lamps.size()):
		var lamp := _lamps[i]
		var target := 0.0
		if i < spots.size():
			target = HEADLAMP_ENERGY
			# A lamp handed to a far-away unit restarts dark instead of sliding.
			if lamp.position.distance_squared_to(spots[i]) > 1.0:
				lamp.light_energy = 0.0
			lamp.position = spots[i]
		lamp.light_energy = lerpf(lamp.light_energy, target, blend)
		lamp.visible = lamp.light_energy > 0.01


func _lamp_spots(budget: int) -> Array[Vector3]:
	var spots: Array[Vector3] = []
	if budget <= 0:
		return spots
	for unit in get_tree().get_nodes_in_group("units"):
		if spots.size() >= budget:
			break
		# The first-person player carries their own lamp (FirstPersonView).
		if unit.get("team") != GameManager.Team.PLAYER or unit.get("is_underground") != true \
				or unit.get("avatar") == true:
			continue
		var at := Presentation3D.to_3d((unit as Node2D).global_position, LAMP_HEIGHT)
		# The shaft lamp already covers anyone standing at the ladder foot.
		var shared := _shaft != null and _shaft.position.distance_squared_to(at) < SHARE_DISTANCE * SHARE_DISTANCE
		for spot in spots:
			if spot.distance_squared_to(at) < SHARE_DISTANCE * SHARE_DISTANCE:
				shared = true
				break
		if not shared:
			spots.append(at)
	return spots


func _make_lamp(reach: float, energy: float) -> OmniLight3D:
	var lamp := OmniLight3D.new()
	lamp.light_color = ArtStyle3D.PALETTE.lamp_warm
	lamp.omni_range = reach
	lamp.omni_attenuation = 1.1
	lamp.light_energy = energy
	if Presentation3D.first_person:
		lamp.light_cull_mask = ~ViewModel3D.LAYER
	lamp.shadow_enabled = false
	add_child(lamp)
	return lamp
