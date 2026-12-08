class_name Hud
extends CanvasLayer
## Screen UI shell: money + Finances button (top-left), year/tax tracker (top-centre),
## icon toolbar with help text (bottom), info panel host (right), toasts and dialogs,
## the stop-picking banner (PickBanner), the cargo setup dialog after picking stops
## (RouteCargoDialog, left) and the bulldoze frame and cursor icon (ToolCursor).
## Sits on canvas layer 2, above ScreenBob (layer 1), so the UI never wobbles.
## Panels themselves live in TrainPanel, StationPanel, FinancePanel and YearDialog.

var main  # Main node

var root: Control
var finance_panel: FinancePanel
var dialog: YearDialog
var info_content: Control  # the TrainPanel / StationPanel currently shown
var pick_banner: PickBanner
var cargo_setup: RouteCargoDialog  # open cargo setup dialog, or null
var tool_cursor: ToolCursor

var _money_label: Label
var _year_label: Label
var _tax_label: Label
var _rise_label: Label
var _year_bar: ProgressBar
var _tool_buttons := {}  # BuildController.Tool -> Button (no button for SELECT)
var _hint_label: Label
var _toast: Label
var _toast_tween: Tween
var _info: PanelContainer
var _info_scroll: ScrollContainer
var _toolbar: PanelContainer
var speed_bar: SpeedBar

## Indexed by BuildController.Tool. "Select" is the no-tool state and has no button.
const TOOL_NAMES := ["Select", "Track", "Station", "Train", "Sign", "Bulldoze"]
const TOOL_BUTTON_SIZE := Vector2(88, 88)
const HINT_FONT := 18
const HINT_WIDTH := 800.0
const TOAST_WIDTH := 640.0
const TOAST_TOP := 170.0  # just under the year panel
const SETUP_TOP := 130.0  # the cargo setup dialog's top, under the money panel


## Node name of a toolbar button, e.g. "Tool_Track" (tests click buttons by name).
static func tool_button_name(t: int) -> String:
	return "Tool_" + TOOL_NAMES[t]


## Number key for a tool: Track 1 … Bulldoze 5 (matches BuildController._unhandled_input).
static func tool_key(t: int) -> int:
	return t


## The tools that have a toolbar button, left to right.
static func toolbar_tools() -> Array[int]:
	var out: Array[int] = []
	for t in range(1, TOOL_NAMES.size()):
		out.append(t)
	return out


func tool_hint(t: int) -> String:
	match t:
		BuildController.Tool.SELECT:
			return "Click a train to edit its route and cargo, or a town/station to see its trade. Pick a tool below to build."
		BuildController.Tool.TRACK:
			return "Track: click tiles - track joins nearby track by itself. $%d/tile · forest +$%d · river bridge +$%d · ocean +$%d." % [
				Config.integer("costs.track"), Config.integer("costs.forest_clear"),
				Config.integer("costs.river_bridge"), Config.integer("costs.ocean_track")]
		BuildController.Tool.STATION:
			return "Station ($%d): place on track. Near a town it trades; anywhere else it is an interchange or waypoint." % Config.integer("costs.station")
		BuildController.Tool.TRAIN:
			return "Train ($%d): place on track, then click stations for stops A and B." % Config.integer("costs.train")
		BuildController.Tool.SIGN:
			return "Sign ($%d): click a track tile to make it one-way - trains may only leave the tile the way the arrow points. Click the sign again to flip it through every track direction." % Config.integer("costs.sign")
		_:
			return "Bulldoze: removes a station, then a sign, then track (%d%% refund). Right-click to stop." % int(Config.num("refund_rate") * 100)


func _ready() -> void:
	layer = 2
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Shared padding for every panel, dialog and tooltip under the Hud (UiKit.theme).
	root.theme = UiKit.theme()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	tool_cursor = ToolCursor.new(main)
	root.add_child(tool_cursor)  # first, so every panel draws over its frame
	_build_money()
	_build_year()
	_build_toolbar()
	_build_speed_bar()
	_build_info()
	_build_toast()
	pick_banner = PickBanner.new(main)
	pick_banner.name = "PickBanner"
	root.add_child(pick_banner)
	finance_panel = FinancePanel.new()
	finance_panel.economy = main.economy
	finance_panel.visible = false
	root.add_child(finance_panel)
	set_tool(0)
	set_speed(main.speed)
	update_top()


func _build_money() -> void:
	var p := UiKit.panel()
	p.position = Vector2(12, 12)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(8))
	p.add_child(hb)
	var coin := TextureRect.new()
	coin.texture = load("res://assets/icons/dollar.png")
	coin.modulate = Color(1.0, 0.85, 0.25)
	coin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	coin.custom_minimum_size = Vector2(36, 36)
	hb.add_child(coin)
	_money_label = UiKit.label("", 30)
	_money_label.custom_minimum_size.x = 150
	hb.add_child(_money_label)
	var fin := UiKit.button("Finances [F]", func(): main.toggle_finances())
	fin.name = "FinancesButton"
	hb.add_child(fin)
	root.add_child(p)


func _build_year() -> void:
	var p := UiKit.panel()
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(2))
	p.add_child(vb)
	var yhb := HBoxContainer.new()
	yhb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(yhb)
	var hg := TextureRect.new()
	hg.texture = load("res://assets/icons/hourglass.png")
	hg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hg.custom_minimum_size = Vector2(28, 28)
	yhb.add_child(hg)
	_year_label = UiKit.label("", 26)
	yhb.add_child(_year_label)
	_year_bar = ProgressBar.new()
	_year_bar.custom_minimum_size = Vector2(340, 10)
	_year_bar.show_percentage = false
	vb.add_child(_year_bar)
	_tax_label = UiKit.label("", 15)
	_tax_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_tax_label)
	_rise_label = UiKit.label("", 14, Color(1.0, 0.72, 0.55))
	_rise_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_rise_label)
	root.add_child(p)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 12)


func _build_toolbar() -> void:
	var bar := UiKit.panel()
	var bvb := VBoxContainer.new()
	bar.add_child(bvb)
	_hint_label = UiKit.label("", HINT_FONT, Color(0.85, 0.9, 1.0))
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.custom_minimum_size.x = HINT_WIDTH
	bvb.add_child(_hint_label)
	var bhb := HBoxContainer.new()
	bhb.alignment = BoxContainer.ALIGNMENT_CENTER
	bhb.add_theme_constant_override("separation", UiKit.gap(10))
	bvb.add_child(bhb)
	# No ButtonGroup: a click only asks the controller to toggle its tool, and set_tool()
	# then sets every button from controller.tool, so at most one is ever lit.
	for i in toolbar_tools():
		var b := Button.new()
		b.name = tool_button_name(i)
		b.tooltip_text = UiKit.tip("%s [%d] (click again to put it away)" % [TOOL_NAMES[i], tool_key(i)])
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = TOOL_BUTTON_SIZE
		var on := StyleBoxFlat.new()
		on.bg_color = Color(0.2, 0.45, 0.75, 0.9)
		on.set_corner_radius_all(8)
		on.border_color = Color(0.55, 0.85, 1.0)
		on.set_border_width_all(2)
		b.add_theme_stylebox_override("pressed", on)
		b.add_theme_stylebox_override("hover_pressed", on)
		b.add_child(ToolIcon.new(i, str(tool_key(i))))
		b.pressed.connect(func(): main.controller.toggle_tool(i))
		bhb.add_child(b)
		_tool_buttons[i] = b
	# Controls help, inside the bar so the wide toolbar can't cover it.
	var help := UiKit.label("WASD / arrows / middle-drag: move   Wheel: zoom   Right-click: bulldoze / put tool away   Esc: put tool away   Space: pause   F: finances", 14, UiKit.TEXT_2)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.custom_minimum_size.x = HINT_WIDTH
	help.name = "ControlsHelp"
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bvb.add_child(help)
	root.add_child(bar)
	_toolbar = bar
	# The hint's line count changes the bar's height after the text is set (containers
	# re-sort deferred), so re-fit the info panel once the bar has actually resized.
	bar.resized.connect(func():
		if _info and _info.visible:
			relayout_info())
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 12)


func _build_speed_bar() -> void:
	speed_bar = SpeedBar.new(main)
	speed_bar.name = "SpeedBar"
	root.add_child(speed_bar)
	speed_bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	speed_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	speed_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 12)


## Show the simulation speed on the speed bar (0 = paused).
func set_speed(s: float) -> void:
	speed_bar.show_speed(s)


func _build_info() -> void:
	_info = UiKit.panel()
	_info_scroll = ScrollContainer.new()
	_info_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_info.add_child(_info_scroll)
	root.add_child(_info)
	_info.visible = false


func _build_toast() -> void:
	_toast = UiKit.label("", 20)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Wrap so a long message stays between the money panel and the info panel.
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast.custom_minimum_size.x = TOAST_WIDTH
	_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	_toast.add_theme_constant_override("outline_size", 6)
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_toast)
	_toast.modulate.a = 0.0


# ---------------------------------------------------------------- top bar

func update_top() -> void:
	var eco: Economy = main.economy
	var due: int = eco.tax() + main.upkeep_now()
	_money_label.text = GameData.format_money(eco.money)
	_money_label.add_theme_color_override("font_color", Color(0.55, 1.0, 0.55) if eco.money >= due else Color(1.0, 0.5, 0.45))
	_year_label.text = "Year %d" % eco.year
	_year_bar.max_value = eco.year_seconds()
	_year_bar.value = eco.year_time
	var left := maxf(0.0, eco.year_seconds() - eco.year_time)
	_tax_label.text = "Tax due in %d:%02d  ·  est. %s (tax %s + upkeep %s)" % [
		int(left) / 60, int(left) % 60, GameData.format_money(due), GameData.format_money(eco.tax()),
		GameData.format_money(main.upkeep_now())]
	var up_pct := (Config.num("upkeep.growth_per_year") - 1.0) * 100.0
	_rise_label.text = "Next year: tax rises +%s to %s · upkeep +%.0f%%" % [
		GameData.format_money(eco.tax_rise()), GameData.format_money(GameData.tax_for_year(eco.year + 1)), up_pct]


## Show tool t as active: the toolbar is redrawn entirely from t (none lit for SELECT).
func set_tool(t: int) -> void:
	for i in _tool_buttons:
		_tool_buttons[i].set_pressed_no_signal(i == t)
	_hint_label.text = tool_hint(t)
	tool_cursor.show_for(t)
	if _info.visible:
		relayout_info()  # the hint's line count changes the toolbar's height


## Tools whose buttons are currently shown pressed (tests: at most one).
func lit_tools() -> Array[int]:
	var out: Array[int] = []
	for i in _tool_buttons:
		if _tool_buttons[i].button_pressed:
			out.append(i)
	return out


func hint_text() -> String:
	return _hint_label.text


func toast(text: String, duration: float = 3.0) -> void:
	_toast.text = text
	_toast.offset_left = 0
	_toast.offset_right = 0
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.size = Vector2.ZERO
	# Below the stop-picking banner while it is up.
	var top := TOAST_TOP
	if pick_banner and pick_banner.visible:
		top = pick_banner.get_global_rect().end.y + UiKit.gap(8)
	_toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, int(top))
	_toast.modulate.a = 1.0
	if _toast_tween:
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(duration)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.5)


func toast_text() -> String:
	return _toast.text if _toast.modulate.a > 0.01 else ""


# ---------------------------------------------------------------- info panel

func show_info(content: Control) -> void:
	if info_content:
		_info_scroll.remove_child(info_content)
		info_content.queue_free()
	info_content = content
	_info_scroll.add_child(content)
	_info.visible = true
	_place_info.call_deferred()


func hide_info() -> void:
	_info.visible = false
	if info_content:
		_info_scroll.remove_child(info_content)
		info_content.queue_free()
		info_content = null


func info_visible() -> bool:
	return _info.visible


func _place_info() -> void:
	if not info_content:
		return
	var vp := root.get_viewport_rect().size
	var want := info_content.get_combined_minimum_size()
	# End the panel above the toolbar: the toolbar is wide enough to reach under it.
	var room := _toolbar.get_global_rect().position.y - 12.0 - 130.0 - _info.get_theme_stylebox("panel").get_minimum_size().y
	_info_scroll.custom_minimum_size = Vector2(want.x + 14, minf(want.y, minf(vp.y - 260, room)))
	_info.size = Vector2.ZERO
	_info.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_info.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	_info.offset_top = 130


## Re-layout after the panel's content changed size (e.g. a stop was added).
func relayout_info() -> void:
	_place_info.call_deferred()


func refresh_info() -> void:
	refresh_pick_banner()
	if cargo_setup and not cargo_setup.refresh():
		close_cargo_setup()
	if _info.visible and info_content and info_content.has_method("refresh"):
		if not info_content.refresh():
			main.deselect()
	if finance_panel.visible:
		finance_panel.refresh()


# ---------------------------------------------------------------- stop picking

## Show/hide and re-word the banner for BuildController's current pick.
func refresh_pick_banner() -> void:
	var was := pick_banner.visible
	pick_banner.refresh()
	if pick_banner.visible:
		# Centred in the space left of the info panel (the train panel is open while picking).
		pick_banner.size = Vector2.ZERO
		pick_banner.set_anchors_preset(Control.PRESET_TOP_LEFT)
		var vp := root.get_viewport_rect().size
		var right := _info.get_global_rect().position.x - 12.0 if _info.visible else vp.x
		var w := pick_banner.get_combined_minimum_size().x
		pick_banner.position = Vector2(maxf(12.0, (right - w) * 0.5), TOAST_TOP)
	if was != pick_banner.visible and _toast.modulate.a > 0.01:
		toast(_toast.text)  # move the toast clear of the banner


## Open the cargo setup dialog for train t's stops (indices). Replaces any open one;
## does nothing if every one of those stops passes through.
func show_cargo_setup(t: Train, stop_indices: Array) -> void:
	close_cargo_setup()
	var d := RouteCargoDialog.new(main, t, stop_indices)
	if not d.has_steps():
		d.free()
		return
	cargo_setup = d
	root.add_child(d)
	# Close the train panel's own cargo lists so each toggle exists only once on screen.
	if info_content is TrainPanel and info_content.train == t and info_content.editing >= 0:
		info_content.editing = -1
		info_content.rebuild_stops()


func close_cargo_setup() -> void:
	if cargo_setup:
		root.remove_child(cargo_setup)
		cargo_setup.queue_free()
		cargo_setup = null


func relayout_cargo_setup() -> void:
	_place_cargo_setup.call_deferred()


## Left edge under the money panel, ending above the toolbar (which reaches under it).
func _place_cargo_setup() -> void:
	if not cargo_setup:
		return
	var room := _toolbar.get_global_rect().position.y - 12.0 - SETUP_TOP
	cargo_setup.fit(room)
	cargo_setup.size = Vector2.ZERO
	cargo_setup.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	cargo_setup.position.y = SETUP_TOP
	# A second pass once the list has its final height.
	await get_tree().process_frame
	if cargo_setup:
		cargo_setup.fit(room)
		cargo_setup.size = Vector2.ZERO


# ---------------------------------------------------------------- dialogs

func show_year_dialog(rep: Dictionary, lost: bool) -> void:
	dialog = YearDialog.new()
	dialog.setup(rep, lost, main)
	add_child(dialog)


func close_year_dialog() -> void:
	if dialog:
		dialog.queue_free()
		dialog = null


func toggle_finances() -> void:
	finance_panel.visible = not finance_panel.visible
	if finance_panel.visible:
		finance_panel.refresh()
