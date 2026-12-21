class_name LayerIndicator
extends Control

const UIThemeTokens = preload("res://scripts/ui/ui_theme_tokens.gd")
const _LAYER_LABELS: Array[String] = ["L1", "L2", "L3", "L4", "L5", "L6", "L7"]


func _ready() -> void:
	custom_minimum_size = Vector2(220, 44)
	EconomyManager.miner_level_changed.connect(_on_miner_level_changed)
	ResearchManager.research_changed.connect(_on_research_changed)
	queue_redraw()


func _on_miner_level_changed(team: GameManager.Team) -> void:
	if team != GameManager.Team.PLAYER:
		return
	queue_redraw()


## Phase 6 branches change layer reach independently of the miner level
## (Deep Delve unlocks everything, Surface Warfare caps at layer 4).
func _on_research_changed(team: GameManager.Team) -> void:
	if team != GameManager.Team.PLAYER:
		return
	queue_redraw()


func _draw() -> void:
	var start: Vector2 = Vector2.ZERO
	var box_size: float = 20.0
	var gap: float = 8.0
	var font: Font = get_theme_font("font", "Label")
	var font_size: int = 10

	for i in range(_LAYER_LABELS.size()):
		var accessible: bool = _is_accessible(i + 1)
		var rect: Rect2 = Rect2(start.x + i * (box_size + gap), start.y, box_size, box_size)
		var border_color: Color = UIThemeTokens.COLOR_PLAYER if accessible else UIThemeTokens.COLOR_TEXT_DIM.darkened(0.3)
		draw_rect(rect, UIThemeTokens.COLOR_RECESSED_BG, true)
		draw_rect(rect, border_color, false, 2.0)

		if accessible:
			draw_rect(rect.grow(-5), UIThemeTokens.COLOR_PLAYER, true)

		var text_pos: Vector2 = rect.position + Vector2(box_size / 2.0, box_size + 14)
		draw_string(font, text_pos, _LAYER_LABELS[i], HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, UIThemeTokens.COLOR_TEXT_DIM)


func _is_accessible(layer: int) -> bool:
	return layer <= max_layer()


## Deepest layer the player's miners can dig right now (the same rule as
## GridMining.count_accessible_unmined_tiles). Shared with the depth ruler.
static func max_layer() -> int:
	if ResearchManager.has_branch(GameManager.Team.PLAYER, "deep_delve"):
		return Constants.LAYERS
	var level: int = EconomyManager.get_miner_level(GameManager.Team.PLAYER)
	var reach: int = Constants.MINER_STATS[level].max_layer
	if ResearchManager.has_branch(GameManager.Team.PLAYER, "surface_war"):
		reach = mini(reach, 4)
	return reach
