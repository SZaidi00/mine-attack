class_name Structure
extends Node2D

## What every placeable building shares (Tower, WallSegment, Lantern,
## LumberCamp): construction, damage, engineer repairs, demolition and salvage.
## Structures are invulnerable while under construction. A destroyed one drops
## half its price as a gold pickup; demolishing it pays a quarter back in the
## currency it was bought with.
##
## A new kind extends this class, names its group in `_group()`, and adds that
## group to GROUPS below.

signal hp_changed(current: int, maximum: int)
signal destroyed(structure: Structure)
signal construction_complete(structure: Structure)

## Every group of structures that can be damaged and repaired.
const GROUPS: Array[StringName] = [&"towers", &"walls", &"lanterns", &"lumber_camps"]
## Everything a player can place, traps included (those have no hit points).
const PLACEABLE_GROUPS: Array[StringName] = [&"towers", &"walls", &"lanterns", &"lumber_camps", &"traps"]

var team: GameManager.Team = GameManager.Team.PLAYER
var max_hp: int = 0
var hp: int = 0
var build_time: float = 0.0
## What was paid for it, upgrades included.
var total_cost: int = 0
## Set by the player's selection; drawn as a gold outline.
var selected: bool = false:
	set(value):
		if selected != value:
			selected = value
			queue_redraw()

## match_time of the last hit taken (drives the engineer repair lockout).
var _last_damage_time: float = -999.0
var _build_progress: float = 0.0
var _is_built: bool = false
## Stats before research, so bonuses never compound when research changes.
var _base_max_hp: int = 0
var _base_build_time: float = 0.0

@onready var _grid: GridWorld = get_node("/root/Main/World/GridWorld")


## Subclasses set their stats first, then call super().
func _ready() -> void:
	add_to_group(_group())
	hp = max_hp
	_base_max_hp = max_hp
	_base_build_time = build_time
	_apply_research_bonuses()
	ResearchManager.research_completed.connect(_on_research_completed)
	ResearchManager.research_changed.connect(_on_research)
	queue_redraw()


# ─── What a kind decides for itself ───

func _group() -> StringName:
	return &""


## Lumber camps are the one kind bought with gold.
func pays_in_timber() -> bool:
	return true


## Called when construction finishes, before construction_complete.
func _on_built() -> void:
	pass


## Called once the structure left its group, destroyed or demolished.
func _on_removed() -> void:
	pass


func _apply_research_bonuses() -> void:
	pass


# ─── Shared life cycle ───

func _on_research_completed(for_team: GameManager.Team, _tech_id: String) -> void:
	_on_research(for_team)


func _on_research(for_team: GameManager.Team) -> void:
	if for_team == team:
		_apply_research_bonuses()


## Research helper: a higher maximum also heals by the difference.
func _set_max_hp(new_max: int) -> void:
	if new_max == max_hp:
		return
	hp = mini(hp + maxi(0, new_max - max_hp), new_max)
	max_hp = new_max
	hp_changed.emit(hp, max_hp)


func is_built() -> bool:
	return _is_built


func get_cell() -> Vector2i:
	return _grid.world_to_grid(global_position)


## Advances construction; true once the structure is finished and may act.
func _construct(delta: float) -> bool:
	if _is_built:
		return true
	_build_progress += delta
	queue_redraw()
	if _build_progress >= build_time:
		_is_built = true
		_on_built()
		construction_complete.emit(self)
	return false


func _process(delta: float) -> void:
	if GameManager.game_active and not GameManager.is_replica:
		_construct(delta)


## A structure as the host reports it (guests only). `progress` is the finished
## part of the construction, 0..1.
func show_state(new_hp: int, new_max_hp: int, built: bool, progress: float) -> void:
	if new_hp != hp or new_max_hp != max_hp:
		hp = new_hp
		max_hp = new_max_hp
		hp_changed.emit(hp, max_hp)
	_build_progress = progress * build_time
	if built and not _is_built:
		_is_built = true
		_on_built()
		construction_complete.emit(self)
	elif not built:
		_is_built = false
	queue_redraw()


## The host says it is gone; `seen` when the guest watched it fall.
func show_removed(seen: bool) -> void:
	if seen:
		_remove()
		return
	remove_from_group(_group())
	_on_removed()
	destroyed.emit(self)
	queue_free()


func take_damage(amount: int) -> void:
	if not _is_built or is_queued_for_deletion():
		return
	hp -= amount
	_last_damage_time = GameManager.match_time
	hp_changed.emit(hp, max_hp)
	queue_redraw()
	if hp <= 0:
		_destroy()


func needs_repair() -> bool:
	return _is_built and hp < max_hp


## True while an engineer may channel repairs: damaged and not hit within the
## lockout window (a live siege can never be out-repaired).
func can_be_repaired() -> bool:
	return needs_repair() and GameManager.match_time - _last_damage_time >= Constants.ENGINEER_REPAIR_LOCKOUT_SEC


## Restores up to amount HP. Returns the HP actually applied, so the engineer
## only charges for real repairs.
func repair(amount: int) -> int:
	var applied: int = mini(amount, max_hp - hp)
	if applied <= 0:
		return 0
	hp += applied
	hp_changed.emit(hp, max_hp)
	queue_redraw()
	return applied


func get_demolish_refund() -> int:
	return roundi(total_cost * Constants.STRUCTURE_DEMOLISH_REFUND_RATIO)


## Player-initiated: pays part of the price back and leaves no salvage.
func demolish() -> void:
	_remove()
	var refund: int = get_demolish_refund()
	if refund <= 0 or not team in GameManager.human_teams:
		return
	if pays_in_timber():
		EconomyManager.add_timber(team, refund)
	else:
		EconomyManager.add_coin(team, refund)


func _destroy() -> void:
	_remove()
	var salvage: int = roundi(total_cost * Constants.STRUCTURE_SALVAGE_RATIO)
	if salvage > 0:
		var pickup: Node2D = preload("res://scenes/effects/coin_pickup.tscn").instantiate()
		pickup.global_position = global_position
		pickup.set("coin_value", salvage)
		get_tree().current_scene.add_child(pickup)


func _remove() -> void:
	remove_from_group(_group())
	_on_removed()
	destroyed.emit(self)
	AudioManager.play("blast", global_position, -6.0)
	queue_free()


## Interaction rect for unit.attack_building(): a zero-height strip at the
## structure's own cell row, so the stand point lands on a walkable cell.
func get_bounds_rect() -> Rect2:
	var top: float = floorf(global_position.y / GridWorld.CELL_SIZE) * GridWorld.CELL_SIZE
	return Rect2(global_position.x - _half_width(), top, _half_width() * 2.0, 0.0)


func _half_width() -> float:
	return 16.0


# ─── Drawing helpers ───

func _team_color() -> Color:
	return GameManager.team_color(team)


## Construction progress, or hit points once damaged, `top` px from the center.
func _draw_status_bar(top: float, width: float = 24.0) -> void:
	if _is_built and hp >= max_hp:
		return
	var pct: float = clampf(float(hp) / max_hp if _is_built else _build_progress / build_time, 0.0, 1.0)
	var color := Color(0.5, 0.8, 1.0)
	if _is_built:
		color = Color.GREEN if pct >= 0.5 else Color.ORANGE
	draw_rect(Rect2(-width / 2.0, top, width, 4.0), Color(0, 0, 0, 0.7), true)
	draw_rect(Rect2(-width / 2.0, top, width * pct, 4.0), color, true)
