class_name ToolCursor
extends Control
## Makes Bulldoze mode impossible to miss: while it is the active tool, a red frame runs
## round the screen edge, a big red "BULLDOZE / Right-click to stop" banner sits centred just
## above the bottom strip (both pulse gently), and the
## bulldoze icon (ToolIcon, dust puff with a red cross) follows the mouse pointer.
## The icon hides while the pointer is over other UI. Full-screen, ignores the mouse,
## and sits first under the Hud root so panels draw over the frame.

const ICON_SIZE := Vector2(52, 52)
const ICON_OFFSET := Vector2(16, 14)   # from the pointer tip, down-right
const FRAME := Color(1.0, 0.3, 0.25, 0.75)
const FRAME_WIDTH := 10.0
const BANNER_BG := Color(0.85, 0.15, 0.1, 0.95)
const BANNER_BORDER := Color.WHITE
const TITLE := "BULLDOZE"
const HINT := "Right-click to stop"
const TITLE_FONT := 28
const HINT_FONT := 18
const PULSE_SPEED := 4.0      # radians per second of the alpha pulse
const PULSE_DEPTH := 0.25     # alpha dips by up to this much

var main
var icon: ToolIcon
var _active := false
var _banner_box: StyleBoxFlat


func _init(m) -> void:
	main = m
	name = "ToolCursor"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	icon = ToolIcon.new(BuildController.Tool.BULLDOZE, "")
	icon.set_anchors_preset(Control.PRESET_TOP_LEFT)
	icon.size = ICON_SIZE
	icon.visible = false
	add_child(icon)
	_banner_box = StyleBoxFlat.new()
	_banner_box.bg_color = BANNER_BG
	_banner_box.border_color = BANNER_BORDER
	_banner_box.set_border_width_all(2)
	_banner_box.set_corner_radius_all(10)


## Called by Hud.set_tool.
func show_for(t: int) -> void:
	_active = t == BuildController.Tool.BULLDOZE
	if not _active:
		icon.visible = false
	queue_redraw()


func is_active() -> bool:
	return _active


func _process(_delta: float) -> void:
	if not _active:
		return
	var vp := get_viewport()
	var p := vp.get_mouse_position() / UiKit.ui_scale()  # screen -> Hud units (scaled layer)
	var over_ui := vp.gui_get_hovered_control() != null
	icon.visible = not over_ui and Rect2(Vector2.ZERO, size).has_point(p)
	icon.position = p + ICON_OFFSET
	queue_redraw()  # the frame and banner pulse


## Where the banner sits (screen coords): centred, just above the bottom strip.
func banner_rect() -> Rect2:
	var font := ThemeDB.fallback_font
	var ts := UiKit.size(TITLE_FONT)
	var hs := UiKit.size(HINT_FONT)
	var w := maxf(font.get_string_size(TITLE, HORIZONTAL_ALIGNMENT_LEFT, -1, ts).x,
		font.get_string_size(HINT, HORIZONTAL_ALIGNMENT_LEFT, -1, hs).x) + UiKit.gap(32)
	var h := ts + hs + UiKit.gap(16)
	var bottom := size.y - FRAME_WIDTH - UiKit.gap(8)
	if main and main.hud and main.hud._toolbar:
		bottom = main.hud._toolbar.get_global_rect().position.y - UiKit.gap(8)
	return Rect2(Vector2(roundf((size.x - w) * 0.5), roundf(bottom - h)), Vector2(roundf(w), roundf(h)))


func _pulse() -> float:
	return 1.0 - PULSE_DEPTH * (0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.001 * PULSE_SPEED))


func _draw() -> void:
	if not _active:
		return
	var a := _pulse()
	draw_rect(Rect2(Vector2.ONE * FRAME_WIDTH * 0.5, size - Vector2.ONE * FRAME_WIDTH), Color(FRAME, FRAME.a * a), false, FRAME_WIDTH)
	var font := ThemeDB.fallback_font
	var ts := UiKit.size(TITLE_FONT)
	var hs := UiKit.size(HINT_FONT)
	var box := banner_rect()
	_banner_box.bg_color = Color(BANNER_BG, BANNER_BG.a * (0.85 + 0.15 * a))
	draw_style_box(_banner_box, box)
	var y := box.position.y + UiKit.gap(6) + ts * 0.82
	var tw := font.get_string_size(TITLE, HORIZONTAL_ALIGNMENT_LEFT, -1, ts).x
	var tx := box.position.x + (box.size.x - tw) * 0.5
	# Drawn twice, 1 px apart, for a bolder title.
	draw_string(font, Vector2(tx, y), TITLE, HORIZONTAL_ALIGNMENT_LEFT, -1, ts, Color.WHITE)
	draw_string(font, Vector2(tx + 1, y), TITLE, HORIZONTAL_ALIGNMENT_LEFT, -1, ts, Color.WHITE)
	var hw := font.get_string_size(HINT, HORIZONTAL_ALIGNMENT_LEFT, -1, hs).x
	draw_string(font, Vector2(box.position.x + (box.size.x - hw) * 0.5, y + UiKit.gap(2) + hs),
		HINT, HORIZONTAL_ALIGNMENT_LEFT, -1, hs, Color(1, 0.92, 0.9))
