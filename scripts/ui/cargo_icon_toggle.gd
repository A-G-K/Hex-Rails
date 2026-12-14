class_name CargoIconToggle
extends Button
## One good as a square toggle in RouteCargoDialog's pick-up / drop-off flows: the resource
## icon with a badge under it (the units waiting at the station for a pick-up toggle, 0
## included; "(wanted)" for a drop-off toggle when the stop's town wants the good). Lit in
## the kind's colour when on (UiKit.PICKUP_COLOR green / UiKit.DROPOFF_COLOR orange, kept
## in the "on_color" meta like UiKit.colored_toggle). Named `<kind>_<stop>_<res>`.

const ICON_SIZE := 36
const BADGE_FONT := 13

var res := -1
var kind := ""
var _icon: TextureRect   # holds the icon texture for as long as the toggle lives
var _badge: Label


func _init(r: int, k: String, stop: int, on_toggle: Callable) -> void:
	res = r
	kind = k
	name = "%s_%d_%d" % [k, stop, r]
	toggle_mode = true
	focus_mode = Control.FOCUS_NONE
	var col := UiKit.PICKUP_COLOR if k == Train.PICKUP else UiKit.DROPOFF_COLOR
	set_meta("on_color", col)
	# Same look as UiKit.colored_toggle (borrowed from a throwaway one).
	var proto := UiKit.colored_toggle("", col, false, func(): pass)
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		add_theme_stylebox_override(state, proto.get_theme_stylebox(state))
	proto.free()
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, UiKit.gap(2))
	add_child(vb)
	_icon = GameData.make_icon(r, ICON_SIZE)
	_icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vb.add_child(_icon)
	_badge = UiKit.label("", BADGE_FONT, Color.WHITE)
	_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(_badge)
	var h := ICON_SIZE + UiKit.size(BADGE_FONT) + UiKit.gap(8)
	custom_minimum_size = Vector2(maxf(ICON_SIZE + UiKit.gap(16), UiKit.size(BADGE_FONT) * 6.2), h)
	toggled.connect(func(_on: bool): on_toggle.call())


## The text under the icon ("12", "0", "(wanted)" or "").
func set_badge(text: String) -> void:
	_badge.text = text


func badge_text() -> String:
	return _badge.text
