extends Node

## Faction system (Revamp Phase 2). Holds each team's FactionData pick, the
## per-team hidden-faction identification state, and the single source of
## truth for faction-modified unit costs. Both picks persist across
## GameManager.reset() like the difficulty choice; the main menu overwrites
## the player pick and re-rolls the enemy pick on Play. A team with no
## faction (empty id, e.g. tests booting main.tscn directly) is fully
## neutral: base costs, base stats, no abilities.

signal faction_identified(team: GameManager.Team)

const FACTIONS: Dictionary = {
	"arcane": preload("res://scripts/resources/factions/arcane.tres"),
	"brute": preload("res://scripts/resources/factions/brute.tres"),
	"industrial": preload("res://scripts/resources/factions/industrial.tres"),
	"wild": preload("res://scripts/resources/factions/wild.tres"),
}

## Cells around the enemy building a scout must reach to identify its faction.
const IDENTIFY_RANGE_CELLS: float = 8.0
const ANYBODY: int = -1

var player_faction_id: String = ""
var enemy_faction_id: String = ""
var third_faction_id: String = ""
var fourth_faction_id: String = ""

## Team -> the sides that have scouted it (a set).
var _identified: Dictionary = GameManager.per_team({})


func set_player_faction(faction_id: String) -> void:
	player_faction_id = faction_id


## The AI's faction is a hidden random pick each match. With three sides or more
## no faction is on the map twice.
func pick_random_enemy_faction() -> void:
	if GameManager.teams.size() < 3:
		enemy_faction_id = FACTIONS.keys()[randi() % FACTIONS.size()]
		return
	var others: Array = FACTIONS.keys()
	others.erase(player_faction_id)
	others.shuffle()
	enemy_faction_id = others[0]
	third_faction_id = others[1]
	fourth_faction_id = others[2]


func get_faction(team: GameManager.Team) -> FactionData:
	return FACTIONS.get([player_faction_id, enemy_faction_id, third_faction_id, fourth_faction_id][team])


## Faction-modified purchase cost; base costs live in Constants.COSTS.
## The unit only this side can train ("" without a faction).
func get_signature_unit(team: GameManager.Team) -> String:
	var faction: FactionData = get_faction(team)
	return faction.signature_unit if faction != null else ""


func get_unit_cost(team: GameManager.Team, unit_id: String) -> int:
	var faction := get_faction(team)
	if faction == null:
		return Constants.COSTS[unit_id]
	return faction.get_unit_cost(unit_id, Constants.COSTS[unit_id])


## Times the gold a side delivers at its keep.
func get_income_multiplier(team: GameManager.Team) -> float:
	var faction := get_faction(team)
	if faction == null or GameManager.teams.size() < 3:
		return 1.0
	return Constants.ROUND_FACTION_INCOME.get(faction.faction_id, 1.0)


func get_starting_coin(team: GameManager.Team) -> int:
	var faction := get_faction(team)
	return Constants.STARTING_COIN + (faction.starting_gold_bonus if faction else 0)


func get_starting_miners(team: GameManager.Team) -> int:
	var faction := get_faction(team)
	return Constants.STARTING_MINERS + (faction.starting_miner_bonus if faction else 0)


## What a structure costs this team right now, after faction pricing and
## research. The one place structure prices are worked out: the build menu, the
## placement check and the AI all ask here. Lanterns are priced per tier
## (Lantern.cost_for).
func get_structure_cost(team: GameManager.Team, kind: String) -> int:
	var faction := get_faction(team)
	match kind:
		"tower":
			var cost: int = faction.tower_cost if faction else Constants.TOWER_COST
			if ResearchManager.has_branch(team, "siege_master"):
				cost = roundi(cost * Constants.SIEGE_MASTER_TOWER_COST_MULT)
			return cost
		"wall":
			var price: int = faction.wall_cost if faction else Constants.PLACED_WALL_COST
			return maxi(1, roundi(price * maxf(0.1, 1.0 - ResearchManager.get_stat_bonus(team, "wall_cost_mult"))))
		"trap":
			return Constants.TRAP_COST
		"lumber_camp":
			return faction.lumber_camp_cost if faction else Constants.LUMBER_CAMP_COST
	return 0


## How many of a structure the team may own, research bonuses included.
func get_structure_limit(team: GameManager.Team, kind: String) -> int:
	match kind:
		"tower":
			return Constants.TOWER_MAX_COUNT + int(ResearchManager.get_stat_bonus(team, "tower_max_count_bonus"))
		"wall":
			var faction := get_faction(team)
			return (faction.wall_max_count if faction else Constants.PLACED_WALL_MAX_COUNT) \
				+ int(ResearchManager.get_stat_bonus(team, "wall_max_count_bonus"))
		"trap":
			return Constants.TRAP_MAX_COUNT
		"lumber_camp":
			return Constants.LUMBER_CAMP_MAX_COUNT
	return 0


## Hidden information: a side's faction is only revealed by seeing one of its
## units or getting within IDENTIFY_RANGE_CELLS of its keep, and only to the side
## that did. Without `by`, the answer is the human's view: does the player know
## `team`, or for the player's own side, does anybody.
func is_faction_identified(team: GameManager.Team, by: int = ANYBODY) -> bool:
	var known_to: Dictionary = _identified[team]
	if by != ANYBODY:
		return known_to.has(by)
	if team == GameManager.Team.PLAYER:
		return not known_to.is_empty()
	return known_to.has(GameManager.Team.PLAYER)


## Without `by`, every side learns it.
func identify_faction(team: GameManager.Team, by: int = ANYBODY) -> void:
	var known: bool = is_faction_identified(team)
	for side in GameManager.teams:
		if side != team and (by == ANYBODY or by == side):
			_identified[team][side] = true
	if not known and is_faction_identified(team):
		faction_identified.emit(team)


func reset() -> void:
	_identified = GameManager.per_team({})
