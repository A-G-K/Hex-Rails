class_name ToolCursor
extends Control
## Makes Bulldoze mode impossible to miss: while it is the active tool, a red frame runs
## round the screen edge with a "BULLDOZE" tag in the bottom-left corner, and the
## bulldoze icon (ToolIcon, dust puff with a red cross) follows the mouse pointer.
## The icon hides while the pointer is over other UI. Full-screen, ignores the mouse,
## and sits first under the Hud root so panels draw over the frame.

const ICON_SIZE := Vector2(52, 52)
const ICON_OFFSET := Vector2(16, 14)   # from the pointer tip, down-right
const FRAME := Color(1.0, 0.3, 0.25, 0.75)
const FRAME_WIDTH := 6.0

var main
var icon: ToolIcon
var _active := false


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
	var p := vp.get_mouse_position()
	var over_ui := vp.gui_get_hovered_control() != null
	icon.visible = not over_ui and Rect2(Vector2.ZERO, size).has_point(p)
	icon.position = p + ICON_OFFSET


func _draw() -> void:
	if not _active:
		return
	draw_rect(Rect2(Vector2.ONE * FRAME_WIDTH * 0.5, size - Vector2.ONE * FRAME_WIDTH), FRAME, false, FRAME_WIDTH)
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(18)
	var text := "BULLDOZE · right-click to stop"
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var box := Rect2(Vector2(FRAME_WIDTH, size.y - FRAME_WIDTH - fs - UiKit.gap(8)), Vector2(tw + UiKit.gap(16), fs + UiKit.gap(8)))
	draw_rect(box, Color(0.55, 0.1, 0.08, 0.9))
	draw_string(font, box.position + Vector2(UiKit.gap(8), fs * 0.82 + UiKit.gap(4) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
