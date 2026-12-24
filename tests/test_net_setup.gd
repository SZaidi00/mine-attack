extends GutTest

# An online match before it starts: the map as data, who sits where, and the
# numbers every machine gives the sides.

var _map: RoundMap


func before_all() -> void:
	_map = RoundMap.roll(7, 4)


func after_all() -> void:
	GridWorld.apply_world_profile()


func _side(alliance: int, faction: String = "") -> Dictionary:
	return {"name": "N", "faction": faction, "alliance": alliance, "human": true, "difficulty": 1}


func _rng(rng_seed: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	return rng


func test_swapping_sides_works_both_ways() -> void:
	for me in range(4):
		assert_eq(MatchSetup.local_team(me, me), 0, "everybody is PLAYER at home")
		var seen: Dictionary = {}
		for team in range(4):
			seen[MatchSetup.local_team(team, me)] = true
			assert_eq(MatchSetup.local_team(MatchSetup.local_team(team, me), me), team)
		assert_eq(seen.size(), 4)


func test_a_map_survives_the_trip() -> void:
	var copy: RoundMap = RoundMap.from_data(bytes_to_var(var_to_bytes(_map.to_data())))
	assert_not_null(copy)
	for team in range(4):
		assert_eq(copy.keep_cell(team), _map.keep_cell(team))
		assert_eq(copy.mine_cell(team), _map.mine_cell(team))
		assert_eq(copy.shaft_column(team), _map.shaft_column(team))
	assert_eq(copy.mountains.size(), _map.mountains.size())
	assert_eq(copy.surface_gold(), _map.surface_gold())
	assert_eq(copy.planted_trees(), _map.planted_trees())
	assert_eq(copy.camera_start, _map.camera_start)
	assert_eq(copy.mine_walls(), _map.mine_walls())


func test_reseating_moves_people_not_ground() -> void:
	var swapped: RoundMap = _map.reseated([2, 1, 0, 3] as Array[int])
	assert_eq(swapped.keep_cell(0), _map.keep_cell(2))
	assert_eq(swapped.mine_cell(2), _map.mine_cell(0))
	assert_eq(swapped.shaft_column(0), _map.shaft_column(2))
	var cell: Vector2i = _map.keep_cell(2) + Vector2i(4, 2)
	assert_eq(_map.ground_owner(cell), 2)
	assert_eq(swapped.ground_owner(cell), 0)
	assert_ne(swapped.camera_start, _map.camera_start, "the camera starts at the own keep")
	assert_eq(swapped.planted_trees(), _map.planted_trees())


func test_every_guest_generates_the_same_ground() -> void:
	var hashes: Dictionary = {}
	for me in [0, 1, 3]:
		var swap: Array[int] = []
		for place in range(4):
			swap.append(MatchSetup.local_team(place, me))
		var layout: RoundMap = RoundMap.from_data(_map.to_data()).reseated(swap)
		GridWorld.apply_world_profile(layout)
		var grid := GridWorld.new()
		grid.map_seed = 7
		grid._map_gen._generate_map()
		grid._map_gen._init_astar()
		grid.forest.generate(layout)
		hashes[HostSync.ground_hash(HostSync.scan_ground(grid), grid.forest.trees)] = true
		grid.free()
	assert_eq(hashes.size(), 1)


func test_allies_sit_together_and_two_sit_apart() -> void:
	for attempt in range(12):
		var pairs: Array[int] = MatchSetup.places([_side(0), _side(1), _side(0), _side(1)], _rng(attempt))
		var first: int = pairs.find(0)
		var ally: int = pairs.find(2)
		assert_true(absi(first - ally) in [1, 3], "neighbours around the crater: %s" % str(pairs))
		var duel: Array[int] = MatchSetup.places([_side(0), _side(1)], _rng(attempt))
		assert_eq(absi(duel.find(0) - duel.find(1)), 2, "across from each other: %s" % str(duel))
		duel.sort()
		assert_eq(duel, [0, 1, 2, 3] as Array[int], "every place has one number")


func test_random_factions_differ() -> void:
	var setup: Dictionary = MatchSetup.create([_side(0, "wild"), _side(1), _side(2), _side(3)], 7, "frostpine")
	var factions: Dictionary = {}
	for side: Dictionary in setup.sides:
		factions[side.faction] = true
	assert_eq(factions.size(), 4)
	assert_eq(setup.sides[0].faction, "wild", "a choice is kept")
	assert_true(MatchSetup.is_valid(setup, 3))
	assert_false(MatchSetup.is_valid(setup, 4))


func test_rubbish_is_not_a_match() -> void:
	assert_false(MatchSetup.is_valid({}, 1))
	assert_false(MatchSetup.is_valid({"sides": [1, 2], "seed": 1, "theme": "", "map": {}}, 1))
	assert_null(RoundMap.from_data({"sides": 4, "places": PackedInt32Array([1, 2])}))
	assert_null(RoundMap.from_data({"sides": "four"}))


func test_messages_survive_the_trip_and_rubbish_does_not() -> void:
	var content: Dictionary = {"a": 1, "b": PackedInt32Array(range(500)), "c": Vector2i(3, 4)}
	assert_eq(NetProtocol.unpack(NetProtocol.pack(NetProtocol.Message.STATE, content)), [NetProtocol.Message.STATE, content])
	assert_eq(NetProtocol.unpack(NetProtocol.pack(NetProtocol.Message.GO)), [NetProtocol.Message.GO, {}])
	assert_lt(NetProtocol.pack(NetProtocol.Message.STATE, content).size(), var_to_bytes(content).size(), "large ones are compressed")
	assert_eq(NetProtocol.unpack(PackedByteArray()), [])
	assert_eq(NetProtocol.unpack(PackedByteArray([200, 0, 1, 2, 3, 4, 5])), [])
	assert_eq(NetProtocol.unpack(PackedByteArray([1, 1, 255, 255, 255, 255, 1, 2, 3])), [], "claims to be huge")


func test_the_summary_is_told_from_where_you_sit() -> void:
	var summary: Dictionary = {"winner": "player", "teams": {"player": {"max_tier": 1}, "enemy": {"max_tier": 2}, "third": {"max_tier": 3}},
		"timeline": [{"t": 5, "player_coin": 10, "enemy_coin": 20, "third_coin": 30, "third_base_hp": 0.5}]}
	var seen: Dictionary = Net.local_summary(summary, 2)
	assert_eq(seen.winner, "third")
	assert_eq(seen.teams.player.max_tier, 3)
	assert_eq(seen.teams.enemy.max_tier, 2)
	assert_eq(seen.timeline[0], {"t": 5, "third_coin": 10, "enemy_coin": 20, "player_coin": 30, "player_base_hp": 0.5})
