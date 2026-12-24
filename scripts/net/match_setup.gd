class_name MatchSetup
extends RefCounted

## An online match before it starts: who plays where. The host makes one from
## the lobby and sends it to every guest; both sides apply it here.
##
## Sides are numbered 0, 1, ... in the host's order, the host being 0. The game's
## whole presentation takes for granted that the person at the machine is side 0
## (PLAYER), so every guest swaps its own number with 0: see local_team.

const SEATS: int = 4
const FACTION_IDS: Array[String] = ["arcane", "brute", "industrial", "wild"]


## `sides`: one Dictionary per side in play, the host first: {name, faction
## ("" = random), alliance, human, difficulty, peer}.
static func create(sides: Array, map_seed: int, theme: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed
	var chosen: Array = []
	for side: Dictionary in sides:
		var entry: Dictionary = side.duplicate()
		if not entry.faction in FACTION_IDS:
			# Something nobody else has, as long as there is such a thing.
			var free: Array = FACTION_IDS.filter(func(id: String) -> bool:
				return not sides.any(func(s: Dictionary) -> bool: return s.faction == id) \
					and not chosen.any(func(s: Dictionary) -> bool: return s.faction == id))
			if free.is_empty():
				free = FACTION_IDS
			entry.faction = free[rng.randi_range(0, free.size() - 1)]
		chosen.append(entry)
	var map: RoundMap = RoundMap.roll(map_seed, SEATS)
	return {"seed": map_seed, "theme": theme, "sides": chosen,
		"map": map.reseated(places(chosen, rng)).to_data(), "id": rng.randi()}


## Which side gets each of the four places around the crater. Allies sit next to
## each other, two lone sides across from each other, and the round starts
## anywhere. Places nobody takes go to the numbers left over.
static func places(sides: Array, rng: RandomNumberGenerator) -> Array[int]:
	var order: Array[int] = []
	order.assign(range(sides.size()))
	for i in range(order.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var kept: int = order[i]
		order[i] = order[j]
		order[j] = kept
	var first_of: Dictionary = {}  # alliance -> where it first comes up
	for i in range(order.size()):
		var alliance: int = sides[order[i]].alliance
		if not first_of.has(alliance):
			first_of[alliance] = i
	var ranked: Array = order.duplicate()
	ranked.sort_custom(func(a: int, b: int) -> bool:
		var ga: int = first_of[sides[a].alliance]
		var gb: int = first_of[sides[b].alliance]
		return ga < gb or (ga == gb and order.find(a) < order.find(b)))
	var ring: Array[int] = [-1, -1, -1, -1]
	var start: int = rng.randi_range(0, SEATS - 1)
	var step: int = 2 if ranked.size() == 2 else 1
	for i in range(ranked.size()):
		ring[(start + i * step) % SEATS] = ranked[i]
	var spare: int = sides.size()
	for place in range(SEATS):
		if ring[place] < 0:
			ring[place] = spare
			spare += 1
	return ring


## Host's number of a side <-> its number on the machine of side `me`. The same
## swap works both ways.
static func local_team(team: int, me: int) -> int:
	if team == me:
		return 0
	return me if team == 0 else team


## The faction id if it is one, else "" (random).
static func known_faction(id: Variant) -> String:
	return id if id is String and id in FACTION_IDS else ""


## False when the data cannot be a match for side `me`.
static func is_valid(setup: Dictionary, me: int) -> bool:
	var sides: Variant = setup.get("sides")
	if not sides is Array or sides.size() < 2 or sides.size() > SEATS or me < 0 or me >= sides.size():
		return false
	if not setup.get("seed") is int or not setup.get("theme") is String or not setup.get("map") is Dictionary:
		return false
	for side: Variant in sides:
		if not side is Dictionary or known_faction(side.get("faction")) == "" or not side.get("name") is String \
				or not side.get("alliance") is int or not side.get("human") is bool \
				or not side.get("difficulty") is int or not GameManager.DIFFICULTY_MODIFIERS.has(side.difficulty):
			return false
	return RoundMap.from_data(setup.map) != null and int(setup.map.sides) == SEATS


## Prepares every manager for the match as side `me` sees it. The caller loads
## the scene afterwards.
static func apply(setup: Dictionary, me: int) -> void:
	var sides: Array = setup.sides
	GameManager.clear_online()
	GameManager.is_replica = me != 0
	GameManager.set_endless_mode(false)
	GameManager.set_first_person_mode(false)
	GameManager.set_adaptive_difficulty(false)
	GameManager.set_random_layout_request(false)
	GameManager.set_map_theme_request(setup.theme)
	GameManager.set_map_seed(setup.seed)
	GameManager.game_speed = 1.0
	# Weather and the volcano, the same for everybody.
	GameManager.set_difficulty(GameManager.Difficulty.NORMAL)
	var humans: Array[GameManager.Team] = []
	var factions: Array[String] = ["", "", "", ""]
	for i in range(sides.size()):
		var side: Dictionary = sides[i]
		var team := local_team(i, me) as GameManager.Team
		GameManager.alliances[team] = side.alliance
		GameManager.side_names[team] = side.name
		GameManager.side_difficulty[team] = side.difficulty
		factions[team] = side.faction
		if side.human:
			humans.append(team)
	GameManager.human_teams = humans
	FactionManager.player_faction_id = factions[0]
	FactionManager.enemy_faction_id = factions[1]
	FactionManager.third_faction_id = factions[2]
	FactionManager.fourth_faction_id = factions[3]
	var swap: Array[int] = []
	for place in range(SEATS):
		swap.append(local_team(place, me))
	GameManager.round_map_request = RoundMap.from_data(setup.map).reseated(swap)
	GameManager.set_online_sides(sides.size())
	GameManager.roll_ai_opener()
	# The lobby showed everybody's faction already.
	for team in GameManager.teams:
		FactionManager.identify_faction(team)
	EntityIds.reset()
	SideOrders.stances.clear()
