class_name ModeHint
extends PanelContainer
## A centred strip at the top of the screen (just under the year panel) shown while the player
## creates or redraws a train line: one short help line, a green Done button (ModeHintDone, only
## when the mode can be finished) and a red Cancel button (ModeHintCancel).
## BuildController shows it through Hud.show_mode_hint and hides it with Hud.hide_mode_hint; the
## Hud places it again (place) whenever the screen, the UI scale or the text changes.

var _label: Label
var _cancel: Button
var _done: Button
var _on_cancel := Callable()
var _on_done := Callable()


func _init() -> void:
	name = "ModeHint"
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.94)
	sb.border_color = Color(UiKit.CARGO_COLOR, 0.9)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(8))
	add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(12))
	add_child(hb)
	_label = UiKit.label("", 18)
	_label.name = "ModeHintText"
	_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(_label)
	_cancel = UiKit.big_button("Cancel", UiKit.CANCEL_COLOR, func(): _pressed())
	_cancel.name = "ModeHintCancel"
	_cancel.tooltip_text = UiKit.tip("Leave this mode (Esc).")
	_done = UiKit.big_button("Done", UiKit.ADD_COLOR, func(): _done_pressed())
	_done.name = "ModeHintDone"
	_done.tooltip_text = UiKit.tip("Finish the line (Enter). It loops back to stop 1.")
	hb.add_child(_done)
	hb.add_child(_cancel)
	visible = false


## Show the strip with `text`; `on_cancel` runs when Cancel is pressed, `on_done` (if valid) when Done is.
func show_text(text: String, on_cancel: Callable, on_done := Callable()) -> void:
	_label.text = text
	_on_cancel = on_cancel
	_on_done = on_done
	_done.visible = on_done.is_valid()
	visible = true


func hide_hint() -> void:
	visible = false
	_on_cancel = Callable()
	_on_done = Callable()


func text() -> String:
	return _label.text


## Centre horizontally at screen y `top` (Hud units; `screen` = UiKit.ui_size of the screen).
func place(top: float, screen: Vector2) -> void:
	size = Vector2.ZERO
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	var sz := get_combined_minimum_size()
	size = sz
	position = Vector2(roundf((screen.x - sz.x) * 0.5), roundf(top))


func _pressed() -> void:
	if _on_cancel.is_valid():
		_on_cancel.call()


func _done_pressed() -> void:
	if _on_done.is_valid():
		_on_done.call()
