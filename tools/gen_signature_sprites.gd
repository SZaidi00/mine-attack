extends SceneTree

## Generator for the 2D sprites of the four faction units (Oracle, Yeti,
## Steambot, Treant), made from their 64x64 HUD icons: scaled to the 48 pixel
## height of the other unit sprites, with an outline in the team's colour. The
## icons are painted in the player's blue, so the enemy's sash and plates are
## turned red as well.
## Run: godot --headless --path . -s tools/gen_signature_sprites.gd

const _UNITS: Array[String] = ["oracle", "yeti", "steambot", "treant"]
const _HEIGHT: int = 48
const _PLAYER_EDGE: Color = Color(0.16, 0.36, 0.75)
const _ENEMY_EDGE: Color = Color(0.72, 0.16, 0.16)
## Hues that count as the player's blue (the Oracle's purple robe does not).
const _BLUE_FROM: float = 0.54
const _BLUE_TO: float = 0.65
const _BLUE_MIN_SATURATION: float = 0.45


func _init() -> void:
	for unit in _UNITS:
		var icon := Image.load_from_file("res://frost_mines_assets/icons/icon_%s.png" % unit)
		icon.convert(Image.FORMAT_RGBA8)
		_make(icon, _PLAYER_EDGE, false).save_png("res://frost_mines_assets/units/%s_player.png" % unit)
		_make(icon, _ENEMY_EDGE, true).save_png("res://frost_mines_assets/units/%s_enemy.png" % unit)
	print("signature sprites generated")
	quit()


func _make(icon: Image, edge: Color, recolor: bool) -> Image:
	var figure := icon.get_region(icon.get_used_rect())
	if recolor:
		_turn_red(figure)
	# One pixel on every side is left for the outline.
	var height := _HEIGHT - 2
	var width := roundi(float(figure.get_width()) * height / figure.get_height())
	figure.resize(width, height, Image.INTERPOLATE_LANCZOS)
	var out := Image.create(width + 2, _HEIGHT, false, Image.FORMAT_RGBA8)
	for y in range(out.get_height()):
		for x in range(out.get_width()):
			var c := _at(figure, x - 1, y - 1)
			if c.a >= 0.5:
				out.set_pixel(x, y, Color(c, 1.0))
			elif _touches(figure, x - 1, y - 1):
				out.set_pixel(x, y, edge)
	return out


func _turn_red(img: Image) -> void:
	for y in range(img.get_height()):
		for x in range(img.get_width()):
			var c := img.get_pixel(x, y)
			if c.h >= _BLUE_FROM and c.h <= _BLUE_TO and c.s >= _BLUE_MIN_SATURATION:
				img.set_pixel(x, y, Color.from_hsv(0.005, minf(1.0, c.s * 1.05), c.v * 0.92, c.a))


func _touches(img: Image, x: int, y: int) -> bool:
	for step: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if _at(img, x + step.x, y + step.y).a >= 0.5:
			return true
	return false


func _at(img: Image, x: int, y: int) -> Color:
	if x < 0 or y < 0 or x >= img.get_width() or y >= img.get_height():
		return Color.TRANSPARENT
	return img.get_pixel(x, y)
