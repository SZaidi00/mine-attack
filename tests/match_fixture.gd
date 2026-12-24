class_name MatchFixture
extends RefCounted

## Shared clean-up for tests that run a live match scene.

const STRUCTURE_GROUPS: Array[StringName] = [&"towers", &"walls", &"lanterns", &"traps", &"lumber_camps"]


## Frees every placed structure (of one team, or of both with team = -1) and
## opens the columns its walls had sealed.
static func free_structures(tree: SceneTree, team: int = -1) -> void:
	for group in STRUCTURE_GROUPS:
		for node in tree.get_nodes_in_group(group):
			if team == -1 or node.get("team") == team:
				node.free()
	var grid: GridWorld = tree.root.get_node_or_null("Main/World/GridWorld")
	if grid == null or team != -1:
		return
	for pos: Vector2i in grid._wall_sealed_cells.keys():
		if grid._astar.is_in_boundsv(pos):
			grid._astar.set_point_solid(pos, grid.forest.has_tree(pos))
	grid._wall_sealed_cells.clear()
