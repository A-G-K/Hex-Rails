class_name SpeedBar
extends PanelContainer
## Bottom-right game speed control: pause plus one button per config speed.steps
## (1×, 2×, 4×). Buttons are named "Speed<n>" (Speed0 = pause). A click asks Main to
## set_speed(); show_speed() then lights exactly the active button from Main.speed.

const BUTTON_SIZE := Vector2(64, 64)
const PAUSED_COLOR := Color(1.0, 0.7, 0.35)

var main
var _buttons := {}  # float speed -> Button
var _status: Label


func _init(m) -> void:
	main = m
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.88)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(10))
	sb.border_color = Color(1, 1, 1, 0.12)
	sb.set_border_width_all(1)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(6))
	add_child(vb)
	_status = UiKit.label("", 16, UiKit.TEXT_2)
	_status.name = "SpeedStatus"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_status)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(6))
	vb.add_child(hb)
	var steps: Array = [0.0]
	for st in Config.value("speed.steps"):
		steps.append(float(st))
	for s in steps:
		var b := Button.new()
		b.name = button_name(s)
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = BUTTON_SIZE
		b.tooltip_text = "Pause [Space]" if s == 0.0 else "Speed %d×" % int(s)
		var on := StyleBoxFlat.new()
		on.bg_color = Color(0.2, 0.45, 0.75, 0.9)
		on.set_corner_radius_all(8)
		on.border_color = Color(0.55, 0.85, 1.0)
		on.set_border_width_all(2)
		b.add_theme_stylebox_override("pressed", on)
		b.add_theme_stylebox_override("hover_pressed", on)
		b.add_child(SpeedIcon.new(s, steps.find(s)))
		b.pressed.connect(func(): main.set_speed(s))
		hb.add_child(b)
		_buttons[s] = b


static func button_name(s: float) -> String:
	return "Speed%d" % int(s)


## Light the button for speed s (and only it) and update the status line.
func show_speed(s: float) -> void:
	for k in _buttons:
		_buttons[k].set_pressed_no_signal(k == s)
	if s == 0.0:
		_status.text = "Paused"
		_status.add_theme_color_override("font_color", PAUSED_COLOR)
	else:
		_status.text = "Speed %d×" % int(s)
		_status.add_theme_color_override("font_color", UiKit.TEXT_2)


## Speeds whose buttons are shown pressed (tests: exactly one).
func lit_speeds() -> Array[float]:
	var out: Array[float] = []
	for k in _buttons:
		if _buttons[k].button_pressed:
			out.append(k)
	return out


func status_text() -> String:
	return _status.text


## A speed button's picture, drawn in code: two bars for pause, else 1, 2 or 3
## play triangles (by position in the steps) with the multiplier underneath.
class SpeedIcon extends Control:
	var value := 0.0
	var arrows := 0

	func _init(v: float, index: int) -> void:
		value = v
		arrows = index
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_FULL_RECT)
		resized.connect(queue_redraw)

	func _draw() -> void:
		var c := size * 0.5 - Vector2(0, 6)
		var col := Color(0.92, 0.95, 1.0)
		if value == 0.0:
			draw_rect(Rect2(c + Vector2(-11, -12), Vector2(8, 24)), col)
			draw_rect(Rect2(c + Vector2(3, -12), Vector2(8, 24)), col)
			return
		var w := 13.0
		var x0 := c.x - arrows * w * 0.5
		for i in arrows:
			var x := x0 + i * w
			draw_colored_polygon(PackedVector2Array([
				Vector2(x, c.y - 10), Vector2(x + w, c.y), Vector2(x, c.y + 10)]), col)
		var font := ThemeDB.fallback_font
		var txt := "%d×" % int(value)
		var fs := UiKit.size(10)
		var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, Vector2(size.x * 0.5 - tw * 0.5, size.y - 6), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UiKit.TEXT_2)
