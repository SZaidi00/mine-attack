class_name EntityIds
extends RefCounted

## Small numbers that name units, keeps and structures in orders and in online
## matches. The machine that simulates the match hands them out as they are
## asked for; a replica gives its copies the number the host used (adopt).

const META := &"net_id"
## Below this: the keeps, KEEP + number of the side at the host. They are there
## from the start on every machine.
const KEEP: int = 1
const FIRST_FREE: int = 10

static var _next: int = FIRST_FREE
static var _nodes: Dictionary = {}  # id -> instance id


static func reset() -> void:
	_next = FIRST_FREE
	_nodes.clear()


static func id_of(node: Object) -> int:
	if node == null or not is_instance_valid(node):
		return 0
	var id: int = node.get_meta(META, 0)
	if id != 0 and _nodes.get(id, 0) == node.get_instance_id():
		return id
	if GameManager.is_replica:
		return 0  # the host has never named it
	id = _next
	_next += 1
	adopt(node, id)
	return id


static func adopt(node: Object, id: int) -> void:
	node.set_meta(META, id)
	_nodes[id] = node.get_instance_id()


static func forget(id: int) -> void:
	_nodes.erase(id)


## The living node with this number, or null.
static func node(id: int) -> Node2D:
	var found: Object = instance_from_id(_nodes[id]) if _nodes.has(id) else null
	if found == null or not is_instance_valid(found) or (found as Node).is_queued_for_deletion():
		return null
	return found as Node2D


static func ids_of(nodes: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for one in nodes:
		var id: int = id_of(one)
		if id != 0:
			out.append(id)
	return out
