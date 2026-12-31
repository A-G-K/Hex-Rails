class_name ModeHint
extends PanelContainer
## A centred strip at the top of the screen (just under the year panel) shown while the player
## creates or redraws a train line: one short help line, a big bright-green "✓ Confirm line" button
## (ModeHintDone, bigger than Cancel, its glow pulsing; only when the mode can be finished, i.e. 2+
## routing points are picked) and a red Cancel button (ModeHintCancel).
## BuildController shows it through Hud.show_mode_hint and hides it with Hud.hide_mode_hint; the
## Hud places it again (place) whenever the screen, the UI scale or the text changes.

## The Confirm button's colour and size (bigger than Cancel's UiKit.BIG_BUTTON_H).
const CONFIRM_COLOR := Color(0.2, 0.78, 0.3)
const CONFIRM_HEIGHT := 64.0
const CONFIRM_FONT := 24

var _label: Label
var _cancel: Button
var _done: Button
var _done_sb: StyleBoxFlat   # the Confirm button's normal style (its glow pulses)
var _pulse_t := 0.0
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
	_cancel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_cancel.tooltip_text = UiKit.tip("Leave this mode (Esc).")
	_done = UiKit.big_button("✓  Confirm line", CONFIRM_COLOR, func(): _done_pressed(), CONFIRM_HEIGHT)
	_done.name = "ModeHintDone"
	_done.add_theme_font_size_override("font_size", UiKit.size(CONFIRM_FONT))
	_done.custom_minimum_size.x = 220
	_done.tooltip_text = UiKit.tip("Finish the line (Enter, right-click, or click the first point again). It loops back to point 1. Backspace undoes the last point.")
	_done_sb = (_done.get_theme_stylebox("normal") as StyleBoxFlat).duplicate()
	_done_sb.shadow_color = Color(CONFIRM_COLOR.lightened(0.3), 0.6)
	_done_sb.border_color = Color(0.75, 1.0, 0.75)
	_done_sb.set_border_width_all(2)
	_done.add_theme_stylebox_override("normal", _done_sb)
	hb.add_child(_done)
	hb.add_child(_cancel)
	visible = false


## Show the strip with `text`; `on_cancel` runs when Cancel is pressed, `on_done` (if valid) when
## Confirm is (Confirm is hidden while on_done is not valid).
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


## Whether the Confirm button shows.
func confirm_visible() -> bool:
	return visible and _done.visible


## Centre horizontally at screen y `top` (Hud units; `screen` = UiKit.ui_size of the screen).
func place(top: float, screen: Vector2) -> void:
	size = Vector2.ZERO
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	var sz := get_combined_minimum_size()
	size = sz
	position = Vector2(roundf((screen.x - sz.x) * 0.5), roundf(top))


## The Confirm button's glow pulses (real time, like the LEVEL UP! button).
func _process(delta: float) -> void:
	if not visible or not _done.visible:
		return
	_pulse_t += delta
	var period := maxf(0.1, Config.num("ui.level_up_pulse_seconds"))
	var k := 0.5 + 0.5 * sin(_pulse_t / period * TAU)
	_done_sb.shadow_size = int(lerpf(2.0, 12.0, k))
	_done_sb.bg_color = CONFIRM_COLOR.lightened(lerpf(0.0, 0.2, k))


func _pressed() -> void:
	if _on_cancel.is_valid():
		_on_cancel.call()


func _done_pressed() -> void:
	if _on_done.is_valid():
		_on_done.call()
