class_name ToolIcon
extends Control
## The picture on one toolbar button, drawn from the game's own art: a real piece of track (TrackTile.draw_rails) for Track, the station and locomotive
## sprites, the sign arrow in its ring, and a dust puff with a red cross for Bulldoze.
## Also draws the tool's keybind number in the top-left corner.

const PUFF := "res://assets/fx/puff.png"
const KEY_COLOR := Color(1.0, 0.9, 0.45)
const KEY_FONT := 13  # small enough for the 64 px buttons

var tool := 0
var key_text := ""
## Textures are loaded once and kept here. A draw call does not hold a reference, so a
## texture loaded inside _draw() is freed when it returns and renders as a white box.
var _tex_main: Texture2D


func _init(t: int, key: String) -> void:
	tool = t
	key_text = key
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)
	add_to_group(TrainViews.LISTENERS)  # redraw with the 3D train once it is baked
	match t:
		BuildController.Tool.STATION: _tex_main = load(Station.TEXTURE)
		BuildController.Tool.TRAIN: _tex_main = load(Train.SPRITES[1])
		BuildController.Tool.SIGN: _tex_main = TrackSign.ARROW
		BuildController.Tool.BULLDOZE: _tex_main = load(PUFF)


func _draw() -> void:
	var c := size * 0.5
	var s := minf(size.x, size.y)  # icon box side
	match tool:
		BuildController.Tool.TRACK:
			# One straight E-W tile, scaled to fit, tilted so it reads as track.
			var k := s / 120.0 * 0.82
			draw_set_transform(c, -0.5, Vector2(k, k))
			TrackTile.draw_rails(self, Vector2.ZERO, [0, 3], TrackTile.Base.GROUND)
			draw_set_transform(Vector2.ZERO)
		BuildController.Tool.STATION:
			_tex(_tex_main, c + Vector2(0, s * 0.04), s * 0.86)
		BuildController.Tool.TRAIN:
			# The 3D model heading down-left when baked (TrainViews), else the 2D sprite.
			var ft := TrainViews.frame(Train.SPRITES[1], Vector2(-1, 0.6))
			_tex(ft if ft else _tex_main, c + (Vector2(0, s * 0.08) if ft else Vector2.ZERO), s * 0.8)
		BuildController.Tool.SIGN:
			# The railway signal, foot at the bottom, its arrow pointing east as an example.
			var k := s * 0.8 / TrackSign.HEIGHT
			TrackSign.draw_signal(self, c + Vector2(0, TrackSign.HEIGHT * k * 0.5), Vector2.RIGHT, k)
		BuildController.Tool.BULLDOZE:
			_tex(_tex_main, c, s * 0.66, Color(0.85, 0.78, 0.68))
			var a := s * 0.2
			for line in [[c + Vector2(-a, -a), c + Vector2(a, a)], [c + Vector2(a, -a), c + Vector2(-a, a)]]:
				draw_line(line[0], line[1], Color(0, 0, 0, 0.6), 7.0)
				draw_line(line[0], line[1], Color(1.0, 0.3, 0.28), 4.0)
	if key_text != "":
		var font := ThemeDB.fallback_font
		var pos := Vector2(5, 2 + UiKit.size(KEY_FONT))
		draw_string_outline(font, pos, key_text, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(KEY_FONT), 5, Color.BLACK)
		draw_string(font, pos, key_text, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(KEY_FONT), KEY_COLOR)


## Draw a texture centred on `at`, scaled so its longer side is `side` pixels.
func _tex(tex: Texture2D, at: Vector2, side: float, tint := Color.WHITE) -> void:
	var ts := tex.get_size()
	var k := side / maxf(ts.x, ts.y)
	var sz := ts * k
	draw_texture_rect(tex, Rect2(at - sz * 0.5, sz), false, tint)
