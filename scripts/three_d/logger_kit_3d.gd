class_name LoggerKit3D
extends RefCounted

## The logger look on a miner model: the pick becomes an axe while the miner
## works timber, and logs ride on the back while it carries wood.

var _pick: Array[Node3D] = []
var _axe: Node3D
var _logs: Node3D


## `pick` are the meshes the axe replaces; `scale` sizes the axe to the pick's
## own space (the imported pick is authored about 1.4 units tall).
static func create(body: Node3D, holder: Node3D, pick: Array[Node3D], at: Transform3D, model_height: float) -> LoggerKit3D:
	var kit := LoggerKit3D.new()
	kit._pick = pick
	var wood: Color = ArtStyle3D.PALETTE["wood"]
	kit._axe = Node3D.new()
	kit._axe.name = "Axe"
	kit._axe.transform = at
	kit._axe.visible = false
	kit._axe.add_child(ArtStyle3D.make_cylinder(0.055, 1.3, wood, 6, Vector3(0.0, 0.42, 0.0)))
	kit._axe.add_child(ArtStyle3D.make_box(Vector3(0.42, 0.3, 0.09), ArtStyle3D.PALETTE["steel"], Vector3(0.22, 0.92, 0.0)))
	kit._axe.add_child(ArtStyle3D.make_box(Vector3(0.1, 0.46, 0.05), ArtStyle3D.PALETTE["steel"].lightened(0.35), Vector3(0.44, 0.92, 0.0)))
	holder.add_child(kit._axe)
	kit._logs = Node3D.new()
	kit._logs.name = "Logs"
	kit._logs.visible = false
	var h: float = model_height
	for i in range(3):
		var log := ArtStyle3D.make_cylinder(h * 0.075, h * 0.62, wood.lightened(0.12 * (i % 2)), 7,
			Vector3(0.0, h * (0.5 + 0.13 * (i / 2)), h * (0.25 + 0.14 * (i % 2))))
		log.rotation.z = PI * 0.5
		kit._logs.add_child(log)
	body.add_child(kit._logs)
	return kit


func sync(unit: Node2D) -> void:
	if not unit is Unit:
		return  # test stand-ins
	var logging: bool = (unit as Unit).job == Unit.Job.TIMBER
	show_axe(logging)
	_logs.visible = (unit as Unit).carried_timber > 0


func show_axe(on: bool) -> void:
	if _axe.visible != on:
		_axe.visible = on
		for part in _pick:
			part.visible = not on
