class_name SettingsDialog
extends ModalDialog
## Settings (the top-left SettingsButton): a "UI size" slider (SettingsUiScale; applied through
## Main.set_ui_size when the drag ends; 100% = config ui.scale, so the slider doesn't move under the mouse while
## dragging) and a "Volume" slider (SettingsVolume; Main.set_volume live, a click on release).
## CloseSettings closes it. Values are saved by Settings. A small grey "Icons by Icons8" link
## (Icons8Credit, https://icons8.com) under the sliders is the Icons8 licence credit.

var _scale_label: Label
var _volume_label: Label
var _dragging := false
var _scale_slider: HSlider
var _volume_slider: HSlider


func setup(m) -> void:
	name = "SettingsDialog"
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiKit.gap(8))
	grid.add_theme_constant_override("v_separation", UiKit.gap(8))
	# UI size
	grid.add_child(UiKit.label("UI size", 18))
	var sc := HSlider.new()
	_style_slider(sc)
	sc.name = "SettingsUiScale"
	_scale_slider = sc
	sc.min_value = Config.num("ui.size_min")
	sc.max_value = Config.num("ui.size_max")
	sc.step = Config.num("ui.size_step")
	sc.value = Settings.ui_size
	sc.custom_minimum_size.x = 260
	sc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sc.focus_mode = Control.FOCUS_NONE
	sc.tooltip_text = UiKit.tip("Size of all buttons, panels and text on screen. Applied when you let go.")
	grid.add_child(sc)
	_scale_label = UiKit.label("", 18)
	_scale_label.custom_minimum_size.x = UiKit.size(18) * 3.0
	grid.add_child(_scale_label)
	sc.drag_started.connect(func(): _dragging = true)
	sc.drag_ended.connect(func(_changed: bool):
		_dragging = false
		m.set_ui_size(sc.value))
	sc.value_changed.connect(func(v: float):
		_show_values(v, -1.0)
		if not _dragging:
			m.set_ui_size(v))
	# Volume
	grid.add_child(UiKit.label("Volume", 18))
	var vol := HSlider.new()
	_style_slider(vol)
	vol.name = "SettingsVolume"
	_volume_slider = vol
	vol.min_value = 0.0
	vol.max_value = 1.0
	vol.step = 0.05
	vol.value = Settings.volume
	vol.custom_minimum_size.x = 260
	vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vol.focus_mode = Control.FOCUS_NONE
	vol.tooltip_text = UiKit.tip("Master volume of every sound.")
	grid.add_child(vol)
	_volume_label = UiKit.label("", 18)
	grid.add_child(_volume_label)
	vol.value_changed.connect(func(v: float):
		_show_values(-1.0, v)
		m.set_volume(v))
	vol.drag_ended.connect(func(_changed: bool): m.sfx.play("select"))
	_show_values(sc.value, vol.value)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", UiKit.gap(10))
	var center := CenterContainer.new()
	center.add_child(grid)
	body.add_child(center)
	# Credits: the Icons8 free licence asks for "Icons by Icons8" with a link (assets/licenses/icons8.txt).
	var credit := LinkButton.new()
	credit.name = "Icons8Credit"
	credit.text = "Icons by Icons8"
	credit.uri = "https://icons8.com"
	credit.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	credit.focus_mode = Control.FOCUS_NONE
	credit.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	credit.add_theme_font_size_override("font_size", UiKit.size(14))
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		credit.add_theme_color_override(state, Color(0.62, 0.64, 0.68))
	credit.tooltip_text = UiKit.tip("Opens icons8.com")
	body.add_child(credit)
	open(m, "Settings", "", [
		{"name": "CloseSettings", "text": "Close", "color": UiKit.CARGO_COLOR, "callback": func(): m.hud.close_settings()}],
		body, {"width": 520.0})


func _show_values(scale_v: float, volume_v: float) -> void:
	if scale_v >= 0.0:
		_scale_label.text = "%d%%" % int(round(scale_v * 100.0))
	if volume_v >= 0.0:
		_volume_label.text = "%d%%" % int(round(volume_v * 100.0))


## Show the saved values (after Main.set_ui_size / set_volume were called from elsewhere).
func sync_values() -> void:
	if _dragging:
		return
	_scale_slider.set_value_no_signal(Settings.ui_size)
	_volume_slider.set_value_no_signal(Settings.volume)
	_show_values(Settings.ui_size, Settings.volume)


## A visible track: a pale bar for the whole range, filled up to the handle in the accent colour.
static func _style_slider(sl: HSlider) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.18)
	track.set_corner_radius_all(3)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	sl.add_theme_stylebox_override("slider", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = UiKit.CARGO_COLOR
	fill.set_corner_radius_all(3)
	fill.content_margin_top = 3
	fill.content_margin_bottom = 3
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
