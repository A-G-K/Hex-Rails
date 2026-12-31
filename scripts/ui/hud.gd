class_name Hud
extends CanvasLayer
## Screen UI shell: money + Finances button (top-left), year/tax tracker (top-centre),
## one flat bottom strip (tool buttons, a "?" controls-help button and the speed buttons; every
## explanation lives in tooltips), info panel host (right), toasts and dialogs,
## the mode hint strip while a line is created or redrawn (ModeHint), the red must-have quota
## banner under the top bar in the year's last quota.warn_seconds, the line setup screen
## (RouteCargoDialog, centre), the compact bottom-left list of lines (LineList) and the bulldoze
## frame and cursor icon (ToolCursor), and the NotificationBar (left edge under the Settings
## button; notify).
## Sits on canvas layer 2, above ScreenBob (layer 1), so the UI never wobbles.
## Panels themselves live in LinePanel, StationPanel, FinancePanel, YearDialog, WinDialog
## and QuotaFailedDialog (all ModalDialog), plus show_confirm; the new-town and town-changes
## showcases show a NewTownBanner (TownChangeBanner for town changes, ContractBanner for auto-assigned
## contracts); a town's level-up and the year-start contract choice (quota.choose true) show a
## ChoicePanel (bottom-centre, above the toolbar);
## a line's Cargo button opens the setup screen (RouteCargoDialog).

var main  # Main node

var root: Control
var finance_panel: FinancePanel
var dialog: YearDialog
var new_town_banner: NewTownBanner  # the new-town, town-changes or contract showcase's banner (Main drives it), or null
## The open choice (town level-up or contract, Main drives it), or null; ChoiceBlocker under it
## swallows HUD clicks while it is shown (not while hidden).
var choice_panel: ChoicePanel
var choice_blocker: Control
## Transparent full-screen Control under the showcase banner (node InputBlocker): while a showcase
## runs it swallows every click on the HUD, and a click skips to the next banner. Null otherwise.
var input_blocker: Control
var debug_maps_button: MenuButton  # debug builds only: gradient heatmaps (Main.show_debug_map)
var debug_map_value: PanelContainer  # debug builds only: hovered tile's gradient value (DebugMapValue)
var _debug_map_label: Label
var _debug_map_cell := Vector2i(-9999, -9999)
var _debug_map_key := ""
var difficulty_dialog: DifficultyDialog  # at the start of a game
var win_dialog: WinDialog  # after the goal year is paid
var quota_failed_dialog: QuotaFailedDialog  # at year end when a quota was missed (game over), or null
var confirm_dialog: ModalDialog  # a yes/no question, or null
var settings_dialog: SettingsDialog  # from the top-left SettingsButton, or null
var settings_button: Button
var _endless_label: Label
var stepper: ProgressStepper  # years 1..goal.win_year, top centre
var info_content: Control  # the LinePanel or StationPanel currently shown
var mode_hint: ModeHint  # strip under the year panel while a line is created or redrawn
var cargo_setup: RouteCargoDialog  # open line setup screen, or null
var line_list: LineList  # bottom-left list of every line (above the bottom strip)
var notification_bar: NotificationBar  # left edge under the Settings button (notify)
const SETUP_MAX_WIDTH := 1500.0   # the line setup screen's widest size
var tool_cursor: ToolCursor

var _money_label: Label
var _year_label: Label  # "Year 3" (small, always shown at the top of the year panel)
var _tax_label: Label   # "Tax due in 1:42" (big, coloured by urgency)
var _tax_amount_label: Label  # "Tax $1,800": the whole year-end charge (tax + upkeep), always red
var _profit_label: Label      # "Profit $600" green / "Profit -$300" red: this year's operating profit (Economy.year_profit)
var _estimate_sep: Label  # the "·" between Tax and Profit
var _last_year_label: Label  # "Last year $Z" under them (hidden in year 1)
var _year_bar: ProgressBar
var _year_fill: StyleBoxFlat
var _hourglass: TextureRect
var _year_panel: PanelContainer
var _tool_buttons := {}  # BuildController.Tool -> Button (no button for SELECT)
var _toast: Label
var _toast_tween: Tween
var _info: PanelContainer
var _info_scroll: ScrollContainer
var _toolbar: PanelContainer
var speed_bar: SpeedBar
var _start_hint: Label  # "Unpause to Start the Year"
var _quota_banner: PanelContainer  # red "Fill must-have quotas: A, B" under the top bar near year end
var _quota_label: Label
const QUOTA_BANNER_COLOR := Color(0.6, 0.12, 0.1, 0.92)

## Indexed by BuildController.Tool. "Select" is the no-tool state and has no button.
const TOOL_NAMES := ["Select", "Track", "Station", "Line", "Bulldoze"]
const TOOL_BUTTON_SIZE := Vector2(64, 64)
const HELP_BUTTON_SIZE := Vector2(48, 64)
const MONEY_FONT := 24  # design size of the money in the bottom strip
const TOAST_WIDTH := 640.0
const YEAR_BAR_COLOR := Color(1.0, 0.85, 0.2)  # the year's time bar (top centre)
const WAIT_COLOR := Color(0.8, 0.85, 0.95)       # "Year starts when your first train runs" (clock waiting)
const WAIT_BAR_COLOR := Color(0.5, 0.52, 0.58)   # the year bar while the clock waits
const WAIT_TEXT := "Year starts when your first train runs"
const TAX_OK_COLOR := Color(1, 1, 1)               # countdown with time to spare
const TAX_WARN_COLOR := Color(1.0, 0.85, 0.2)      # last ui.tax_warn_seconds
const TAX_DANGER_COLOR := Color(1.0, 0.45, 0.4)    # can't pay the tax, or the last ui.tax_alarm_seconds
const MONEY_OK_COLOR := Color(0.55, 1.0, 0.55)    # money covers the tax; the ▲ verdict
const TAX_AMOUNT_COLOR := Color(1.0, 0.45, 0.4)    # "Tax $1,800" in the estimate line (always red)
const ESTIMATE_SEP_COLOR := Color(0.6, 0.65, 0.75)
const TAX_FONT := 26
const LINE_FONT := 18  # the estimate line and the waiting note


## Node name of a toolbar button, e.g. "Tool_Track" (tests click buttons by name).
static func tool_button_name(t: int) -> String:
	return "Tool_" + TOOL_NAMES[t]


## Number key for a tool: Track 1 … Bulldoze 4 (matches BuildController._unhandled_input).
static func tool_key(t: int) -> int:
	return t


## The tools that have a toolbar button, left to right.
static func toolbar_tools() -> Array[int]:
	var out: Array[int] = []
	for t in range(1, TOOL_NAMES.size()):
		out.append(t)
	return out


## What a tool does, for its button's tooltip (SELECT: what a click does with no tool,
## shown first in the "?" tooltip). Costs come from the config.
func tool_hint(t: int) -> String:
	match t:
		BuildController.Tool.SELECT:
			return "Click a train, line, town or station to see it; pick a tool to build."
		BuildController.Tool.TRACK:
			return "Drag to lay track; drag onto other track to join it. $%d/tile · forest +$%d · jungle +$%d · marsh +$%d · river bridge +$%d · ocean +$%d." % [
				Config.integer("costs.track"), Config.integer("costs.forest_clear"), Config.integer("costs.jungle_clear"),
				Config.integer("costs.marsh_build"), Config.integer("costs.river_bridge"), Config.integer("costs.ocean_track")]
		BuildController.Tool.STATION:
			return "$%d. Place the station building on open land (not on track). Then click the yellow arrows around it to add platforms (track cost only): trains stop, load and unload on platforms. Next to a town it trades with that town and shares its stock with the town's other stations; elsewhere it is a depot for interchanges." % Config.integer("costs.station")
		BuildController.Tool.LINE:
			return "Create a train line: click routing points one after another (stations or track); a dotted line shows the route the next click adds. Finish with right-click, Confirm, Enter or by clicking the first point again (2+ points); trains run it as a loop. Backspace undoes the last point."
		_:
			return "Removes a station (or a platform), then track, or clears forest and jungle for a fee (%d%% refund on removals). Drag to remove more; right-click to stop." % int(Config.num("refund_rate") * 100)


## Tooltip of a tool button: "Track [1]: what it does and costs".
func tool_tooltip(t: int) -> String:
	return UiKit.tip("%s [%d]: %s\n(click again to put it away)" % [TOOL_NAMES[t], tool_key(t), tool_hint(t)])


## The "?" button's tooltip: the no-tool hint, then one control per line.
func controls_help_text() -> String:
	return UiKit.tip("\n".join([
		tool_hint(BuildController.Tool.SELECT),
		"",
		"WASD / arrows / middle-drag: move the map",
		"Wheel: zoom",
		"1-4: tools (press again to put away)",
		"Esc / right-click: put the tool away",
		"Right-click with nothing selected: bulldoze",
		"Space: pause",
		"Tab: speed",
		"F: finances",
	]))


func _ready() -> void:
	layer = 2
	scale = Vector2.ONE * UiKit.ui_scale()  # all screen UI (config ui.scale)
	root = Control.new()
	# The layer is scaled, so the root covers the screen in Hud units (UiKit.ui_size), not the viewport.
	root.position = Vector2.ZERO
	root.size = UiKit.ui_size(main)
	get_viewport().size_changed.connect(_on_resized)
	# Shared padding for every panel, dialog and tooltip under the Hud (UiKit.theme).
	root.theme = UiKit.theme()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	tool_cursor = ToolCursor.new(main)
	root.add_child(tool_cursor)  # first, so every panel draws over its frame
	_build_year()
	_build_toolbar()
	_build_info()
	_build_settings_button()
	_build_line_list()
	_build_mode_hint()
	_build_notification_bar()
	_build_toast()
	_build_quota_banner()
	finance_panel = FinancePanel.new()
	finance_panel.economy = main.economy
	finance_panel.visible = false
	root.add_child(finance_panel)
	set_tool(0)
	set_speed(main.speed)
	update_top()


## Left end of the bottom strip: coin, money (green if the year-end tax is covered, red if
## not; see update_top) and a compact Finances button (F; the tooltip says what it opens).
func _build_money(row: HBoxContainer) -> void:
	var coin := TextureRect.new()
	coin.texture = load("res://assets/icons/dollar.png")
	coin.modulate = Color(1.0, 0.85, 0.25)
	coin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	coin.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	coin.custom_minimum_size = Vector2(32, 32)
	coin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	coin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(coin)
	_money_label = UiKit.label("", MONEY_FONT)
	_money_label.name = "Money"
	_money_label.custom_minimum_size.x = 120
	_money_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_money_label)
	var fin := UiKit.button("Finances", func(): main.toggle_finances())
	fin.name = "FinancesButton"
	fin.focus_mode = Control.FOCUS_NONE
	fin.custom_minimum_size.y = TOOL_BUTTON_SIZE.y
	fin.tooltip_text = UiKit.tip("Finances [F]: income, spending and the money graph.")
	row.add_child(fin)


## Top-centre panel: a centred top row with the small "Year 3" beside the ProgressStepper, and
## under it the YearStrip with two blocks: the hourglass and the big "Tax due in 1:42" (white, yellow near the end, red
## and pulsing when it can't be paid or time is nearly up) over the year bar | "Tax $1,800 ·
## Profit $600" (the year-end tax (tax + upkeep) in red, this year's profit green or red) over a
## small grey "Last year $Z" (hidden in year 1). The breakdown and next year's rise are in the tooltip.
func _build_year() -> void:
	var p := UiKit.panel()
	p.mouse_filter = Control.MOUSE_FILTER_STOP  # so the tooltip shows
	var col := VBoxContainer.new()
	col.name = "YearColumn"
	col.add_theme_constant_override("separation", UiKit.gap(2))
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(col)
	# Top row, centred: "Year N" and the goal stepper side by side.
	var top := HBoxContainer.new()
	top.name = "YearTop"
	top.alignment = BoxContainer.ALIGNMENT_CENTER
	top.add_theme_constant_override("separation", UiKit.gap(8))
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(top)
	_year_label = UiKit.label("", 16, Color(0.8, 0.85, 0.95))
	_year_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_year_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(_year_label)
	stepper = ProgressStepper.new()
	top.add_child(stepper)
	_endless_label = UiKit.label("Endless mode", 14, Color(1, 0.85, 0.25))
	_endless_label.name = "EndlessLabel"
	_endless_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_endless_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_endless_label.visible = false
	top.add_child(_endless_label)
	var strip := HBoxContainer.new()
	strip.name = "YearStrip"
	strip.add_theme_constant_override("separation", UiKit.gap(10))
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(strip)
	# Middle: countdown over the year bar.
	var mid := VBoxContainer.new()
	mid.add_theme_constant_override("separation", UiKit.gap(2))
	mid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(mid)
	var thb := HBoxContainer.new()
	thb.alignment = BoxContainer.ALIGNMENT_CENTER
	thb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid.add_child(thb)
	var hg := TextureRect.new()
	hg.texture = load("res://assets/icons/hourglass.png")
	hg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hg.custom_minimum_size = Vector2(28, 28)
	hg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thb.add_child(hg)
	_hourglass = hg
	_tax_label = UiKit.label("", TAX_FONT)
	thb.add_child(_tax_label)
	_year_bar = ProgressBar.new()
	_year_bar.custom_minimum_size = Vector2(240, 10)
	_year_bar.show_percentage = false
	_year_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_year_fill = StyleBoxFlat.new()
	_year_fill.bg_color = YEAR_BAR_COLOR
	_year_fill.set_corner_radius_all(3)
	_year_bar.add_theme_stylebox_override("fill", _year_fill)
	mid.add_child(_year_bar)
	strip.add_child(_strip_separator())
	# Right: tax and profit, with last year's profit under them.
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", UiKit.gap(0))
	right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(right)
	var bhb := HBoxContainer.new()
	bhb.name = "EstimateLine"
	bhb.alignment = BoxContainer.ALIGNMENT_CENTER
	bhb.add_theme_constant_override("separation", UiKit.gap(4))
	bhb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(bhb)
	_tax_amount_label = UiKit.label("", LINE_FONT, TAX_AMOUNT_COLOR)
	_tax_amount_label.name = "TaxAmount"
	bhb.add_child(_tax_amount_label)
	_estimate_sep = UiKit.label("·", LINE_FONT, ESTIMATE_SEP_COLOR)
	_estimate_sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bhb.add_child(_estimate_sep)
	_profit_label = UiKit.label("", LINE_FONT, MONEY_OK_COLOR)
	_profit_label.name = "ProfitEstimate"
	bhb.add_child(_profit_label)
	_last_year_label = UiKit.label("", 13, ESTIMATE_SEP_COLOR)
	_last_year_label.name = "LastYear"
	_last_year_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_last_year_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(_last_year_label)
	for l in [_tax_amount_label, _profit_label]:
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(p)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 12)
	_year_panel = p


func _strip_separator() -> VSeparator:
	var v := VSeparator.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return v


## Screen y just under the year panel: the top of the toast, pick banner, info panel and
## cargo setup dialog, so none of them covers the year/tax tracker (its height follows UiKit.PAD).
func below_year() -> float:
	return _year_panel.get_global_rect().end.y + UiKit.gap(8)


## The bottom strip, one row: tool buttons | "?" | speed buttons. No text in the bar:
## each button explains itself in its tooltip.
func _build_toolbar() -> void:
	var bar := UiKit.panel()
	var bhb := HBoxContainer.new()
	bhb.alignment = BoxContainer.ALIGNMENT_CENTER
	bhb.add_theme_constant_override("separation", UiKit.gap(4))
	bar.add_child(bhb)
	_build_money(bhb)
	bhb.add_child(VSeparator.new())
	# No ButtonGroup: a click only asks the controller to toggle its tool, and set_tool()
	# then sets every button from controller.tool, so at most one is ever lit.
	for i in toolbar_tools():
		var b := Button.new()
		b.name = tool_button_name(i)
		b.tooltip_text = tool_tooltip(i)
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
	bhb.add_child(VSeparator.new())
	# Controls help: a "?" whose tooltip lists the keys.
	var help := Button.new()
	help.name = "ControlsHelp"
	help.text = "?"
	help.focus_mode = Control.FOCUS_NONE
	help.custom_minimum_size = HELP_BUTTON_SIZE
	help.add_theme_font_size_override("font_size", UiKit.size(22))
	help.mouse_default_cursor_shape = Control.CURSOR_HELP
	help.tooltip_text = controls_help_text()
	bhb.add_child(help)
	bhb.add_child(VSeparator.new())
	speed_bar = SpeedBar.new(main)
	speed_bar.name = "SpeedBar"
	bhb.add_child(speed_bar)
	root.add_child(bar)
	_toolbar = bar
	bar.resized.connect(func():
		if _info and _info.visible:
			relayout_info()
		if cargo_setup:
			relayout_cargo_setup()
		relayout_line_list())
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 12)


## Show the simulation speed on the speed bar (0 = paused).
func set_speed(s: float) -> void:
	speed_bar.show_speed(s)


## Top-left corner: "⚙ Settings" (SettingsButton) opens the SettingsDialog.
func _build_settings_button() -> void:
	settings_button = UiKit.button("⚙ Settings", func(): main.toggle_settings())
	settings_button.name = "SettingsButton"
	settings_button.tooltip_text = UiKit.tip("Settings: UI size and volume")
	settings_button.add_theme_font_size_override("font_size", UiKit.size(16))
	settings_button.set_anchors_preset(Control.PRESET_TOP_LEFT)
	settings_button.position = Vector2(UiKit.gap(4), UiKit.gap(4))
	root.add_child(settings_button)
	if OS.is_debug_build():
		_build_debug_maps_button()


## Debug builds only: "Maps ▾" (DebugMapsButton) right of SettingsButton. Its menu lists "Off",
## "All products" and every gradient map (WorldMap.gradients) grouped under section headers
## (GradientMaps.group); picking one calls Main.show_debug_map.
func _build_debug_maps_button() -> void:
	var b := MenuButton.new()
	b.name = "DebugMapsButton"
	b.text = "Maps ▾"
	b.flat = false
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = UiKit.tip("Debug: show a generation gradient map over the world")
	b.add_theme_font_size_override("font_size", UiKit.size(16))
	b.set_anchors_preset(Control.PRESET_TOP_LEFT)
	root.add_child(b)
	debug_maps_button = b
	var keys: Array = []  # menu id -> key ("" = Off)
	var popup := b.get_popup()
	popup.add_theme_font_size_override("font_size", UiKit.size(16))
	b.about_to_popup.connect(func():
		popup.clear()
		keys.clear()
		popup.add_item("Off", 0)
		keys.append("")
		popup.add_item("All products", keys.size())
		keys.append(GradientDebugView.ALL_KEY)
		var g = main.world.get("gradients")
		if g != null:
			# Grouped by GradientMaps.group(key) ("Sources", "Mixes", "Tier 1", "Tier 2+"), each under
			# a section header, groups in order of first appearance.
			var groups: Array[String] = []
			var by_group := {}
			for k in g.keys():
				var grp := str(g.group(k)) if g.has_method("group") else ""
				if not by_group.has(grp):
					by_group[grp] = []
					groups.append(grp)
				by_group[grp].append(k)
			for grp in groups:
				if grp != "":
					popup.add_separator(grp)
				for k in by_group[grp]:
					popup.add_item(g.label(k), keys.size())
					keys.append(k))
	popup.id_pressed.connect(func(id: int):
		if id >= 0 and id < keys.size():
			main.show_debug_map(keys[id]))
	# DebugFps: "FPS 60 · 16.7 ms" right of the Maps button, refreshed 4× a second in real time
	# (a Timer that also runs while the tree is paused).
	var fps := UiKit.label("FPS -", 16, UiKit.TEXT)
	fps.name = "DebugFps"
	fps.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fps.add_theme_color_override("font_outline_color", Color.BLACK)
	fps.add_theme_constant_override("outline_size", 4)
	root.add_child(fps)
	var timer := Timer.new()
	timer.wait_time = 0.25
	timer.autostart = true
	timer.process_mode = Node.PROCESS_MODE_ALWAYS
	timer.timeout.connect(func():
		var f := Engine.get_frames_per_second()
		fps.text = "FPS %d · %.1f ms" % [roundi(f), 1000.0 / maxf(f, 1.0)])
	fps.add_child(timer)
	var place := func():
		b.position = Vector2(settings_button.position.x + settings_button.size.x + UiKit.gap(4), settings_button.position.y)
		fps.position = Vector2(b.position.x + b.size.x + UiKit.gap(4),
			b.position.y + roundf((b.size.y - fps.size.y) * 0.5))
	settings_button.resized.connect(place)
	b.resized.connect(place)
	place.call_deferred()
	_build_debug_map_value()


## Debug builds only: DebugMapValue, a small dark box next to the mouse that shows the hovered
## tile's value on the gradient map shown (Main.debug_map_view). Updated in _process.
func _build_debug_map_value() -> void:
	var p := UiKit.panel(0.85)
	p.name = "DebugMapValue"
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := p.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	sb.set_content_margin_all(UiKit.gap(6))
	sb.set_corner_radius_all(6)
	p.add_theme_stylebox_override("panel", sb)
	var l := UiKit.label("", 14, UiKit.TEXT)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 3)
	p.add_child(l)
	p.visible = false
	root.add_child(p)
	debug_map_value = p
	_debug_map_label = l


func _process(_delta: float) -> void:
	if debug_map_value != null:
		_update_debug_map_value()


## Shows DebugMapValue at the mouse while a gradient map is on and the mouse is over the map
## (not over UI, not during an input-locking showcase); the text is rebuilt only when the
## hovered cell or the map changes.
func _update_debug_map_value() -> void:
	var view = main.get("debug_map_view")
	var on: bool = view != null and view.visible and not main.input_locked() \
		and get_viewport().gui_get_hovered_control() == null
	var c := Vector2i(-1, -1)
	if on:
		c = Hex.from_pixel(main.get_global_mouse_position())
		on = Hex.in_bounds(c)
	if not on:
		debug_map_value.visible = false
		_debug_map_cell = Vector2i(-9999, -9999)
		return
	var key: String = view.current_key()
	if c != _debug_map_cell or key != _debug_map_key:
		_debug_map_cell = c
		_debug_map_key = key
		_debug_map_label.text = debug_map_text(main.world.gradients, key, c)
		debug_map_value.reset_size()
	var at := get_viewport().get_mouse_position() / UiKit.ui_scale() \
		+ Vector2(UiKit.gap(16), UiKit.gap(16))
	var room := UiKit.ui_size(main) - debug_map_value.size
	debug_map_value.position = Vector2(clampf(at.x, 0.0, maxf(room.x, 0.0)), clampf(at.y, 0.0, maxf(room.y, 0.0)))
	debug_map_value.visible = true


## DebugMapValue's text for map `key` at cell c: "Coal 0.62", "Coal 0.00 (noise 0.48, needs
## 0.61)" under a product's cut-off, "Elevation 0.41", or for GradientDebugView.ALL_KEY every
## product with a patch there ("Coal 0.62 · Grain 0.10", else "No product patch").
static func debug_map_text(g: GradientMaps, key: String, c: Vector2i) -> String:
	if g == null:
		return ""
	if key == GradientDebugView.ALL_KEY:
		var parts: Array[String] = []
		for k in g.keys():
			if g.is_product(k) and g.value(k, c) > 0.0:
				parts.append("%s %.2f" % [g.label(k), g.value(k, c)])
		return " · ".join(parts) if not parts.is_empty() else "No product patch"
	var v := g.value(key, c)
	if g.is_product(key) and v <= 0.0:
		return "%s %.2f (noise %.2f, needs %.2f)" % [g.label(key), v, g.raw(key, c), g.threshold(key)]
	return "%s %.2f" % [g.label(key), v]


## The UI scale changed (Settings): scale the layer and lay everything out again.
func apply_ui_scale() -> void:
	scale = Vector2.ONE * UiKit.ui_scale()
	_on_resized()


## Screen size or UI scale changed: the root covers the screen in Hud units, and every panel,
## banner and open dialog is placed again.
func _on_resized() -> void:
	root.size = UiKit.ui_size(main)
	relayout_info()
	relayout_line_list()
	relayout_cargo_setup()
	relayout_mode_hint()
	_place_new_town_banner.call_deferred()
	_place_choice_panel.call_deferred()
	if _toast and _toast.modulate.a > 0.01:
		toast(_toast.text)
	if finance_panel:
		finance_panel.center_on_screen()
	if settings_dialog:
		settings_dialog.sync_values()
	for ch in get_children():
		if ch is ModalDialog:
			ch._fit()
	update_top()


func show_settings() -> void:
	close_settings()
	settings_dialog = SettingsDialog.new()
	add_child(settings_dialog)
	settings_dialog.setup(main)


func close_settings() -> void:
	if settings_dialog:
		settings_dialog.queue_free()
		settings_dialog = null


func toggle_settings() -> void:
	if settings_dialog:
		close_settings()
	else:
		show_settings()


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
	_start_hint = UiKit.label("Unpause to Start the Year", 30, Color(1.0, 0.92, 0.55))
	_start_hint.name = "YearStartHint"
	_start_hint.add_theme_color_override("font_outline_color", Color.BLACK)
	_start_hint.add_theme_constant_override("outline_size", 8)
	_start_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_start_hint.visible = false
	root.add_child(_start_hint)


## The red quota warning (QuotaBanner), hidden until update_top shows it.
func _build_quota_banner() -> void:
	_quota_banner = PanelContainer.new()
	_quota_banner.name = "QuotaBanner"
	var sb := StyleBoxFlat.new()
	sb.bg_color = QUOTA_BANNER_COLOR
	sb.border_color = Color(1.0, 0.45, 0.4)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(6))
	_quota_banner.add_theme_stylebox_override("panel", sb)
	_quota_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_quota_label = UiKit.label("", 20)
	_quota_label.name = "QuotaBannerText"
	_quota_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_quota_banner.add_child(_quota_label)
	_quota_banner.visible = false
	root.add_child(_quota_banner)


## Show the banner while Main.quota_warning_active() (under quota.warn_seconds left in the year
## and quota towns unmet).
func _update_quota_banner() -> void:
	var towns: Array = []
	if main.quota_warning_active():
		towns = main.quotas.unmet_towns()
	_quota_banner.visible = not towns.is_empty()
	if towns.is_empty():
		return
	var text := "Fill must-have quotas: " + QuotaFailedDialog._names(towns)
	if _quota_label.text != text:
		_quota_label.text = text
		_quota_banner.reset_size()
	var vp := UiKit.ui_size(root)
	_quota_banner.position = Vector2(roundf((vp.x - _quota_banner.size.x) * 0.5), below_year())


## The banner's text, for tests ("" when hidden).
func quota_banner_text() -> String:
	return _quota_label.text if _quota_banner.visible else ""


# ---------------------------------------------------------------- top bar

func update_top() -> void:
	_update_start_hint()
	_update_quota_banner()
	var eco: Economy = main.economy
	var tax: int = eco.tax()
	var upkeep: int = main.upkeep_now()
	var due: int = tax + upkeep
	var can_pay: bool = eco.money >= due
	_money_label.text = GameData.format_money(eco.money)
	_money_label.add_theme_color_override("font_color", MONEY_OK_COLOR if can_pay else TAX_DANGER_COLOR)
	_year_bar.max_value = eco.year_seconds()
	if not eco.clock_started:
		# Waiting for the first train: a small grey note instead of the countdown.
		_set_tax_font(LINE_FONT)
		_tax_label.text = WAIT_TEXT
		_tax_label.add_theme_color_override("font_color", WAIT_COLOR)
		_tax_label.modulate.a = 1.0
		_hourglass.modulate.a = 0.4
		_year_bar.value = 0.0
		_year_fill.bg_color = WAIT_BAR_COLOR
	else:
		_set_tax_font(TAX_FONT)
		_hourglass.modulate.a = 1.0
		_year_bar.value = eco.year_time
		var left := maxf(0.0, eco.year_seconds() - eco.year_time)
		_tax_label.text = "Tax due in %d:%02d" % [int(left) / 60, int(left) % 60]
		var col := TAX_OK_COLOR
		var alarm: bool = left <= Config.num("ui.tax_alarm_seconds")
		if not can_pay or alarm:
			col = TAX_DANGER_COLOR
		elif left <= Config.num("ui.tax_warn_seconds"):
			col = TAX_WARN_COLOR
		_tax_label.add_theme_color_override("font_color", col)
		# Pulse in the last seconds (real time, so it also shows while paused).
		_tax_label.modulate.a = 0.55 + 0.45 * absf(cos(Time.get_ticks_msec() * 0.005)) if alarm else 1.0
		_year_fill.bg_color = YEAR_BAR_COLOR if can_pay else TAX_DANGER_COLOR
	_update_estimate(eco, due)
	_update_line_button()
	_year_label.text = "Year %d" % eco.year
	stepper.set_state(eco.year, main.endless)
	stepper.visible = not main.endless
	_endless_label.visible = main.endless
	_last_year_label.visible = eco.year > 1
	_last_year_label.text = "Last year profit " + GameData.format_money(eco.last_year_profit)
	var up_pct := (Config.num("upkeep.growth_per_year") - 1.0) * 100.0
	var tip_text := "Tax at year end: %s (tax %s + upkeep %s)." % [GameData.format_money(due),
		GameData.format_money(tax), GameData.format_money(upkeep)]
	if not can_pay:
		tip_text += "\nYour money doesn't cover the tax right now."
	tip_text += "\nNext year: tax rises +%s to %s, upkeep +%.0f%%." % [GameData.format_money(eco.tax_rise()),
		GameData.format_money(GameData.tax_for_year(eco.year + 1)), up_pct]
	var tip := UiKit.tip(tip_text)
	if _year_panel.tooltip_text != tip:
		_year_panel.tooltip_text = tip


## The toolbar's Line button (Tool_Line) looks dimmed while a new line can't be started
## (Main.new_line_problem, e.g. no money for its first train) and its tooltip adds why. It stays
## clickable: the controller refuses with a toast. Only touched when the reason changes.
func _update_line_button() -> void:
	var b: Button = _tool_buttons.get(BuildController.Tool.LINE)
	if b == null:
		return
	var why: String = main.new_line_problem()
	if b.get_meta("line_problem", "") == why:
		return
	b.set_meta("line_problem", why)
	b.modulate = Color(1, 1, 1, 0.45) if why != "" else Color.WHITE
	var tip := tool_tooltip(BuildController.Tool.LINE)
	if why != "":
		tip = UiKit.tip("%s [%d]: %s\n%s" % [TOOL_NAMES[BuildController.Tool.LINE], tool_key(BuildController.Tool.LINE), why,
			tool_hint(BuildController.Tool.LINE)])
	b.tooltip_text = tip


## The line under the bar: "Tax $Y · Profit $Z" (Z red when negative). Only "Tax $Y" while the clock waits.
## "Unpause to Start the Year", centred under the top bar while a new year waits for its first unpause.
func _update_start_hint() -> void:
	var show: bool = main.awaiting_year_start and main.speed == 0.0 and main.get_tree().paused == false \
		and new_town_banner == null and dialog == null \
		and quota_failed_dialog == null and choice_panel == null
	_start_hint.visible = show
	if show:
		_start_hint.reset_size()
		var vp := UiKit.ui_size(root)
		_start_hint.position = Vector2((vp.x - _start_hint.size.x) * 0.5, below_year() + UiKit.gap(60))


func _update_estimate(eco: Economy, due: int) -> void:
	_tax_amount_label.text = "Tax " + GameData.format_money(due)
	_estimate_sep.visible = eco.clock_started
	_profit_label.visible = eco.clock_started
	if not eco.clock_started:
		return
	_profit_label.text = "Profit " + GameData.format_money(eco.year_profit)
	_profit_label.add_theme_color_override("font_color", MONEY_OK_COLOR if eco.year_profit >= 0 else TAX_DANGER_COLOR)


## The line's texts, for tests: [tax, profit] ("" for a hidden part).
func estimate_texts() -> Array:
	return [_tax_amount_label.text, _profit_label.text if _profit_label.visible else ""]


## The profit's colour (MONEY_OK_COLOR when not negative, TAX_DANGER_COLOR when negative).
func profit_color() -> Color:
	return _profit_label.get_theme_color("font_color")


## The countdown's colour right now (tests: white, yellow when warned, red when it can't be paid,
## WAIT_COLOR grey while the clock waits for the first train).
func tax_color() -> Color:
	return _tax_label.get_theme_color("font_color")


## The countdown row's font size (design size; UiKit.size adds the boost). Only touches the
## theme when it changes.
func _set_tax_font(design: int) -> void:
	var px := UiKit.size(design)
	if _tax_label.get_theme_font_size("font_size") != px:
		_tax_label.add_theme_font_size_override("font_size", px)


## Show tool t as active: the toolbar is redrawn entirely from t (none lit for SELECT).
func set_tool(t: int) -> void:
	for i in _tool_buttons:
		_tool_buttons[i].set_pressed_no_signal(i == t)
	tool_cursor.show_for(t)


## Tools whose buttons are currently shown pressed (tests: at most one).
func lit_tools() -> Array[int]:
	var out: Array[int] = []
	for i in _tool_buttons:
		if _tool_buttons[i].button_pressed:
			out.append(i)
	return out


func toast(text: String, duration: float = 3.0) -> void:
	_toast.text = text
	_toast.offset_left = 0
	_toast.offset_right = 0
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.size = Vector2.ZERO
	# Below the mode hint strip while it is up.
	var top := below_year()
	if mode_hint and mode_hint.visible:
		top = mode_hint.get_global_rect().end.y + UiKit.gap(8)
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
	var vp := UiKit.ui_size(root)
	var want := info_content.get_combined_minimum_size()
	# End the panel above the toolbar: the toolbar is wide enough to reach under it.
	var top := below_year()
	var room := _toolbar.get_global_rect().position.y - 12.0 - top - _info.get_theme_stylebox("panel").get_minimum_size().y
	_info_scroll.custom_minimum_size = Vector2(want.x + 14, minf(want.y, minf(vp.y - 260, room)))
	_info.size = Vector2.ZERO
	_info.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_info.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	_info.offset_top = top


## Re-layout after the panel's content changed size (e.g. a stop was added).
func relayout_info() -> void:
	_place_info.call_deferred()


func refresh_info() -> void:
	refresh_line_list()
	if cargo_setup and not cargo_setup.refresh():
		close_cargo_setup()
	if _info.visible and info_content and info_content.has_method("refresh"):
		if not info_content.refresh():
			main.deselect()
	if finance_panel.visible:
		finance_panel.refresh()


# ---------------------------------------------------------------- line list

func _build_line_list() -> void:
	line_list = LineList.new(main)
	root.add_child(line_list)  # after the toolbar, so it draws over its left end


func refresh_line_list() -> void:
	if line_list:
		line_list.refresh()
		if line_list.visible:
			relayout_line_list()  # rows may have grown or shrunk


func relayout_line_list() -> void:
	_place_line_list.call_deferred()


## Flush in the screen's bottom-left corner (left and bottom edges). It overlaps the left end
## of the centred bottom strip and draws over it (added after the toolbar).
func _place_line_list() -> void:
	if not line_list or not _toolbar:
		return
	var sz := line_list.get_combined_minimum_size()
	if line_list.size != sz:
		line_list.size = sz  # also shrinks it after a collapse or a removed row
	var pos := Vector2(0.0, roundf(UiKit.ui_size(root).y - sz.y))
	if line_list.position != pos:
		line_list.position = pos


# ---------------------------------------------------------------- notifications

func _build_notification_bar() -> void:
	notification_bar = NotificationBar.new(main)
	root.add_child(notification_bar)
	settings_button.resized.connect(_place_notification_bar)
	_place_notification_bar.call_deferred()


## Add a line to the notification bar (Main's events: a town can level up, a train collision, a
## must-have at risk). kind = NotificationBar.INFO / WARN / CRITICAL; where = a world Vector2 the
## camera glides to when it is clicked, or null.
func notify(text: String, kind := NotificationBar.INFO, where: Variant = null) -> void:
	if notification_bar == null:
		return
	notification_bar.push(text, kind, where)
	_place_notification_bar.call_deferred()


## Left edge, under the Settings button (and the debug buttons beside it).
func _place_notification_bar() -> void:
	if notification_bar == null or settings_button == null:
		return
	notification_bar.position = Vector2(UiKit.gap(4), settings_button.position.y + settings_button.size.y + UiKit.gap(8))


# ---------------------------------------------------------------- mode hint

func _build_mode_hint() -> void:
	mode_hint = ModeHint.new()
	root.add_child(mode_hint)


## Show the strip while a line is created or redrawn; Cancel runs `on_cancel`, Done `on_done`.
func show_mode_hint(text: String, on_cancel: Callable, on_done := Callable()) -> void:
	mode_hint.show_text(text, on_cancel, on_done)
	relayout_mode_hint()


func hide_mode_hint() -> void:
	mode_hint.hide_hint()


func mode_hint_visible() -> bool:
	return mode_hint != null and mode_hint.visible


func relayout_mode_hint() -> void:
	_place_mode_hint.call_deferred()


func _place_mode_hint() -> void:
	if mode_hint and mode_hint.visible:
		mode_hint.place(below_year(), UiKit.ui_size(root))


# ---------------------------------------------------------------- line setup

## Main.open_line_setup(line) calls this to show the line's setup screen (cargo lists of every
## station stop). The line panel steps aside while it is open; with no station on the line there
## is nothing to set up, so the setup ends at once.
func show_line_setup(line: TrainLine) -> void:
	close_cargo_setup(false)
	var d := RouteCargoDialog.new(main, line)
	if not d.has_steps():
		d.free()
		toast("This line has no stations to set up. Add a station stop first.", 4.0)
		main.end_line_setup.call_deferred()
		return
	cargo_setup = d
	root.add_child(d)
	_info.visible = false
	relayout_cargo_setup()


## Close the setup screen (and end the line setup when `end_setup`).
func close_cargo_setup(end_setup := true) -> void:
	if cargo_setup:
		root.remove_child(cargo_setup)
		cargo_setup.queue_free()
		cargo_setup = null
		_info.visible = info_content != null
	if end_setup and main.setup_line:
		main.end_line_setup()


func relayout_cargo_setup() -> void:
	_place_cargo_setup.call_deferred()


## Centred on screen between the year panel and the toolbar (it ends above the toolbar),
## up to 90% of the screen wide (capped at SETUP_MAX_WIDTH).
func _place_cargo_setup() -> void:
	for pass_n in 2:  # a second pass once the list has its final height
		if not cargo_setup:
			return
		var top := below_year()
		var room := _toolbar.get_global_rect().position.y - 12.0 - top
		var vw := UiKit.ui_size(root).x
		cargo_setup.fit(minf(vw * 0.9, SETUP_MAX_WIDTH) - 40.0, room)
		cargo_setup.size = Vector2.ZERO
		cargo_setup.set_anchors_preset(Control.PRESET_TOP_LEFT)
		var sz := cargo_setup.get_combined_minimum_size()
		var vp := UiKit.ui_size(root)
		cargo_setup.size = sz
		cargo_setup.position = Vector2(roundf((vp.x - sz.x) * 0.5), roundf(top + maxf(0.0, (room - sz.y) * 0.5)))
		if pass_n == 0:
			await get_tree().process_frame


# ---------------------------------------------------------------- dialogs

func show_year_dialog(rep: Dictionary, lost: bool) -> void:
	dialog = YearDialog.new()
	dialog.setup(rep, lost, main)
	add_child(dialog)


func close_year_dialog() -> void:
	if dialog:
		dialog.queue_free()
		dialog = null


## The new-town showcase's banner for `town` (Main._show_next_new_town), centred under the year
## panel; `on_done` runs when its time is up or it is clicked. Replaces any open one.
func show_new_town_banner(town: Town, on_done: Callable) -> void:
	_show_banner(NewTownBanner.new(town, on_done))


## The town-changes showcase's banner (Main._show_next_town_change) for one entry of
## Main.resource_changes() (NewTownBanner.changes_banner, node TownChangeBanner), same slot and place.
func show_town_change_banner(entry: Dictionary, on_done: Callable) -> void:
	_show_banner(NewTownBanner.changes_banner(entry, on_done))


## The contract showcase's banner (Main._show_next_contract, quota.choose false) for one auto-assigned
## contract {town, need} (NewTownBanner.contract_banner, node ContractBanner), same slot and place.
func show_contract_banner(entry: Dictionary, on_done: Callable) -> void:
	_show_banner(NewTownBanner.contract_banner(entry, on_done))


func _show_banner(b: NewTownBanner) -> void:
	close_new_town_banner()
	_open_input_blocker()
	new_town_banner = b
	root.add_child(new_town_banner)
	_place_new_town_banner.call_deferred()


## Puts the InputBlocker over the whole HUD (on top of everything shown so far; the banner goes
## above it). Main.input_locked also stops the map and camera.
func _open_input_blocker() -> void:
	if input_blocker != null:
		root.move_child(input_blocker, -1)
		return
	input_blocker = Control.new()
	input_blocker.name = "InputBlocker"
	input_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	input_blocker.set_anchors_preset(Control.PRESET_FULL_RECT)
	input_blocker.gui_input.connect(_on_blocker_input)
	root.add_child(input_blocker)


## A click on the blocker skips to the next banner, like a click on the banner (the wheel does not).
func _on_blocker_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	input_blocker.accept_event()
	var mb := event as InputEventMouseButton
	if mb.pressed and mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE] \
			and new_town_banner != null:
		new_town_banner.finish()


func _close_input_blocker() -> void:
	if input_blocker:
		input_blocker.queue_free()
		input_blocker = null


func _place_new_town_banner() -> void:
	if new_town_banner == null:
		return
	new_town_banner.reset_size()
	var vp := UiKit.ui_size(root)
	new_town_banner.position = Vector2(roundf((vp.x - new_town_banner.size.x) * 0.5), below_year() + UiKit.gap(24))


## Closes the showcase banner and the InputBlocker (the next banner, if any, brings it back).
func close_new_town_banner() -> void:
	_close_input_blocker()
	if new_town_banner:
		new_town_banner.queue_free()
		new_town_banner = null


# ---------------------------------------------------------------- year-start choices

## Show the year-start choice `p` (Main._show_choice): docked bottom-centre above the toolbar, with
## the ChoiceBlocker under it swallowing every other HUD click while it is open. Replaces any open one.
func show_choice_panel(p: ChoicePanel) -> void:
	close_choice_panel()
	choice_blocker = Control.new()
	choice_blocker.name = "ChoiceBlocker"
	choice_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	choice_blocker.set_anchors_preset(Control.PRESET_FULL_RECT)
	choice_blocker.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton:
			choice_blocker.accept_event())
	root.add_child(choice_blocker)
	choice_panel = p
	root.add_child(p)
	p.resized.connect(_place_choice_panel)
	_place_choice_panel.call_deferred()


## Collapse the choice to its Show button (hidden = true: the map and HUD take input again) or open it.
func set_choices_hidden(hidden: bool) -> void:
	if choice_panel == null:
		return
	choice_panel.set_collapsed(hidden)
	if choice_blocker:
		choice_blocker.visible = not hidden
	_place_choice_panel.call_deferred()


func close_choice_panel() -> void:
	if choice_blocker:
		choice_blocker.queue_free()
		choice_blocker = null
	if choice_panel:
		choice_panel.queue_free()
		choice_panel = null


## Bottom-centre, its bottom just above the toolbar (never above the year panel).
func _place_choice_panel() -> void:
	if choice_panel == null or not is_instance_valid(choice_panel):
		return
	var sz := choice_panel.get_combined_minimum_size()
	if choice_panel.size != sz:
		choice_panel.size = sz
	var vp := UiKit.ui_size(root)
	var bottom := _toolbar.get_global_rect().position.y - UiKit.gap(8)
	var y := maxf(below_year(), bottom - sz.y)
	var pos := Vector2(roundf((vp.x - sz.x) * 0.5), roundf(y))
	if choice_panel.position != pos:
		choice_panel.position = pos


## The top of the open choice strip (Hud units), or the toolbar's top when no strip shows: Main
## centres a focused town between the year panel and this.
func choice_panel_top() -> float:
	if choice_panel != null and is_instance_valid(choice_panel):
		return choice_panel.get_global_rect().position.y
	return _toolbar.get_global_rect().position.y


## The game-over dialog when quota towns weren't satisfied by year end; QuotaRestart calls main.restart.
func show_quota_failed(towns: Array) -> void:
	close_quota_failed_dialog()
	quota_failed_dialog = QuotaFailedDialog.new()
	add_child(quota_failed_dialog)
	quota_failed_dialog.setup(towns, main)


func close_quota_failed_dialog() -> void:
	if quota_failed_dialog:
		quota_failed_dialog.queue_free()
		quota_failed_dialog = null


## The difficulty dialog shown when a game starts; its buttons call main.set_difficulty.
func show_difficulty() -> void:
	close_difficulty_dialog()
	difficulty_dialog = DifficultyDialog.new()
	add_child(difficulty_dialog)
	difficulty_dialog.setup(main)


func close_difficulty_dialog() -> void:
	if difficulty_dialog:
		difficulty_dialog.queue_free()
		difficulty_dialog = null


## The goal-year dialog (game still paused): WinRestart / WinContinue.
func show_win_dialog(year: int) -> void:
	close_win_dialog()
	win_dialog = WinDialog.new()
	win_dialog.setup(year, main)
	add_child(win_dialog)


func close_win_dialog() -> void:
	if win_dialog:
		win_dialog.queue_free()
		win_dialog = null


## A yes/no question; on_yes runs after Yes. Replaces any open one.
func show_confirm(message: String, on_yes: Callable, yes_text := "Yes") -> void:
	close_confirm()
	var d := ModalDialog.new()
	d.name = "ConfirmDialog"
	confirm_dialog = d
	add_child(d)
	d.open(main, "", message, [
		{"name": "ConfirmNo", "text": "No", "color": UiKit.CARGO_COLOR, "callback": func(): _answer_confirm(null)},
		{"name": "ConfirmYes", "text": yes_text, "color": UiKit.CANCEL_COLOR, "callback": func(): _answer_confirm(on_yes)}],
		null, {"width": 480.0})


func _answer_confirm(on_yes) -> void:
	main.sfx.play("close")
	close_confirm()
	if on_yes is Callable and on_yes.is_valid():
		on_yes.call()


func close_confirm() -> void:
	if confirm_dialog:
		confirm_dialog.queue_free()
		confirm_dialog = null


func toggle_finances() -> void:
	finance_panel.visible = not finance_panel.visible
	if finance_panel.visible:
		finance_panel.refresh()
