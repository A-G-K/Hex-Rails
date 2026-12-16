extends SceneTree
## Drives the game with real input events (mouse, keyboard, GUI buttons) and saves
## screenshots. Needs a display:
##   xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . --display-driver x11 --rendering-driver opengl3 -s tests/test_input.gd
## Set SHOT=<dir> to save screenshots.
## (v0.2.5: the train, sign, stop-picking, setup-screen and train-list steps were removed with those
## features; the UI rework adds line steps.)

const U := preload("res://tests/test_util.gd")

var main
var shot_dir := OS.get_environment("SHOT")
var shot_n := 0


func frames(n: int) -> void:
	for i in n:
		await process_frame


func shot(label: String) -> void:
	if shot_dir == "":
		return
	await frames(3)
	shot_n += 1
	root.get_viewport().get_texture().get_image().save_png("%s/input_%02d_%s.png" % [shot_dir, shot_n, label])


## Number of distinct colours (16 levels per channel) in a screen rect of the current
## frame. A texture that failed to draw shows as one flat block (1–3 colours).
func distinct_colors(r: Rect2i) -> int:
	await frames(2)
	var img := root.get_viewport().get_texture().get_image()
	r = r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var seen := {}
	for y in range(r.position.y, r.end.y, 2):
		for x in range(r.position.x, r.end.x, 2):
			var c := img.get_pixel(x, y)
			seen[int(c.r * 15.0) * 256 + int(c.g * 15.0) * 16 + int(c.b * 15.0)] = true
	return seen.size()


const TOOL_KEYS: Array[Key] = [KEY_ESCAPE, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5]


func tool_button(t: int) -> Button:
	return find_control(main.hud, func(n): return n is Button and n.name == Hud.tool_button_name(t))


## Make t the active tool with its number key (keys toggle, so only press if needed).
func use_tool(t: int) -> void:
	if main.controller.tool != t:
		await key(TOOL_KEYS[t])


## Back to select mode (no tool).
func no_tool() -> void:
	await key(KEY_ESCAPE)


## The toolbar shows exactly the controller's tool: one lit button, or none in select mode.
func check_lit(when: String) -> void:
	await frames(1)
	var lit: Array[int] = main.hud.lit_tools()
	var want: Array[int] = []
	if main.controller.tool != BuildController.Tool.SELECT:
		want.append(main.controller.tool)
	U.check(lit == want, "toolbar lights %s, matching the tool, %s" % [lit, when])


## The info panel (right) must end above the toolbar (bottom), which reaches under it.
func check_info_clear(when: String) -> void:
	await frames(3)
	var ir: Rect2 = main.hud._info.get_global_rect()
	var tr: Rect2 = tool_button(BuildController.Tool.TRACK).get_parent().get_parent().get_parent().get_global_rect()
	U.check(main.hud.info_visible() and not ir.intersects(tr), "info panel %s stays clear of the toolbar %s, %s" % [ir, tr, when])


func to_screen(world: Vector2) -> Vector2:
	return root.get_viewport().get_canvas_transform() * world


func mouse_move(p: Vector2, held := false) -> void:
	Input.warp_mouse(p)
	var ev := InputEventMouseMotion.new()
	ev.position = p
	ev.global_position = p
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	Input.parse_input_event(ev)
	await frames(1)


func mouse_button(p: Vector2, pressed: bool, button := MOUSE_BUTTON_LEFT) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = p
	ev.global_position = p
	ev.button_index = button
	ev.pressed = pressed
	ev.button_mask = (MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if pressed else 0
	Input.parse_input_event(ev)
	await frames(1)


func click(p: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	await mouse_move(p)
	await mouse_button(p, true, button)
	await mouse_button(p, false, button)


## Press on the first cell, move with the button held through the rest, release.
func drag_cells(cells: Array) -> void:
	var p0 := to_screen(Hex.center(cells[0]))
	await mouse_move(p0)
	await mouse_button(p0, true)
	for c in cells.slice(1):
		await mouse_move(to_screen(Hex.center(c)), true)
	await mouse_button(to_screen(Hex.center(cells[-1])), false)


func click_cell(c: Vector2i, button := MOUSE_BUTTON_LEFT) -> void:
	await click(to_screen(Hex.center(c)), button)


func key(code: Key, hold_frames := 1) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	await frames(hold_frames)
	var up := ev.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	await frames(1)


func find_control(node: Node, pred: Callable) -> Control:
	if node is Control and node.is_visible_in_tree() and pred.call(node):
		return node
	for ch in node.get_children():
		var f := find_control(ch, pred)
		if f:
			return f
	return null


## Click a visible button by node name or by text.
func click_button(name_or_text: String) -> bool:
	var b := find_control(main.hud, func(n): return n is Button and (n.name == name_or_text or n.text == name_or_text))
	if b == null:
		print("  (button not found: %s)" % name_or_text)
		return false
	# A button inside a scrolling panel may be clipped out of view; scroll to it first,
	# as a player would, so the click doesn't fall through to the map.
	var p := b.get_parent()
	while p and not p is ScrollContainer:
		p = p.get_parent()
	if p and not p.get_global_rect().encloses(b.get_global_rect()):
		print("  (scrolled %s into view: %s was outside %s)" % [name_or_text, b.get_global_rect(), p.get_global_rect()])
		p.ensure_control_visible(b)
		await frames(2)
	await click(b.get_global_rect().get_center())
	return true


func look_at_cells(cells: Array, max_zoom := 0.8) -> void:
	var r := Rect2(Hex.center(cells[0]), Vector2.ZERO)
	for c in cells:
		r = r.expand(Hex.center(c))
	var vp := root.get_viewport().get_visible_rect().size
	# Fit the cells in the band between the top bars and the toolbar (whose height
	# depends on the text size), so clicks on them never land on the HUD.
	# Under the year panel and the stop-picking banner (which sits under the year panel).
	var top := maxf(300.0, main.hud.below_year() + 150.0)
	var bottom := vp.y - 260.0
	var tb := tool_button(BuildController.Tool.TRACK)
	if tb:
		bottom = tb.get_parent().get_parent().get_parent().get_global_rect().position.y - 50.0
	var z := clampf(minf((vp.x - 800) / maxf(r.size.x, 1.0), (bottom - top) / maxf(r.size.y, 1.0)), 0.25, max_zoom)
	main.camera.set_zoom_level(z)
	main.camera.position = r.get_center() + Vector2(120, vp.y * 0.5 - (top + bottom) * 0.5) / z
	main.camera.force_update_scroll()
	await frames(2)


func _initialize() -> void:
	main = U.start_game(self)
	await frames(5)
	U.check(main.hud.toast_text() == "", "no welcome message at the start: '%s'" % main.hud.toast_text())
	# Padding: the Hud's theme adds UiKit.PAD to buttons and gaps, and more to tooltips.
	var base_theme := ThemeDB.get_default_theme()
	var th: Theme = main.hud.root.theme
	U.check(th == UiKit.theme(), "the Hud uses the shared UiKit theme")
	var tip_sb := th.get_stylebox("panel", "TooltipPanel")
	var tip_base := base_theme.get_stylebox("panel", "TooltipPanel")
	U.check(UiKit.PAD == 8 and tip_sb.get_content_margin(SIDE_LEFT) >= tip_base.get_content_margin(SIDE_LEFT) + UiKit.TOOLTIP_PAD.x
		and tip_sb.get_content_margin(SIDE_TOP) >= tip_base.get_content_margin(SIDE_TOP) + UiKit.TOOLTIP_PAD.y,
		"tooltips are padded: %d/%d px (Godot default %d/%d)" % [tip_sb.get_content_margin(SIDE_LEFT), tip_sb.get_content_margin(SIDE_TOP),
		tip_base.get_content_margin(SIDE_LEFT), tip_base.get_content_margin(SIDE_TOP)])
	U.check(th.get_stylebox("normal", "Button").get_content_margin(SIDE_LEFT) >= base_theme.get_stylebox("normal", "Button").get_content_margin(SIDE_LEFT) + UiKit.PAD
		and th.get_constant("separation", "VBoxContainer") >= base_theme.get_constant("separation", "VBoxContainer") + UiKit.PAD,
		"buttons and rows get %d px more room" % UiKit.PAD)
	U.check(Array(UiKit.tip("a b c d e f g h i j k l m n o p q r s t u v w x y z aa bb cc dd").split("\n")).all(func(l): return l.length() <= UiKit.TOOLTIP_CHARS),
		"long tooltips wrap at %d characters" % UiKit.TOOLTIP_CHARS)
	main.economy.money = 60000
	main.economy.year_time = -1.0e6
	await mouse_move(tool_button(BuildController.Tool.TRACK).get_global_rect().get_center())
	await frames(60)
	await shot("toolbar_tooltip")
	await mouse_move(Vector2(5, 5))

	var route: Dictionary = U.find_trade_route(main, 14, 6)
	var path: Array = route["path"]
	await look_at_cells(path)

	# --- tools: number keys toggle a tool on and off; no tool = select mode
	var BT := BuildController.Tool
	U.check(main.controller.tool == BT.SELECT and main.hud.lit_tools().is_empty(), "the game starts with no tool and no button lit")
	await key(KEY_1)
	U.check(main.controller.tool == BT.TRACK, "key 1 selects Track")
	await check_lit("after key 1")
	await key(KEY_1)
	U.check(main.controller.tool == BT.SELECT, "pressing the active tool's key puts it away")
	await check_lit("after key 1 again")
	var help_btn := find_control(main.hud, func(n): return n is Button and n.name == "ControlsHelp") as Button
	U.check(help_btn != null and help_btn.tooltip_text.begins_with("Click a train, town or station"),
		"the ? tooltip starts with what a click does with no tool")
	await key(KEY_5)
	await key(KEY_ESCAPE)
	U.check(main.controller.tool == BT.SELECT, "Esc puts the tool away")
	await check_lit("after Esc")

	# --- icon toolbar: big icon buttons (no Select), keybind number in the corner
	var vp_rect := root.get_viewport().get_visible_rect()
	U.check(find_control(main.hud, func(n): return n is Button and n.name == "Tool_Select") == null, "there is no Select button")
	var n_buttons := 0
	for i in Hud.toolbar_tools():
		var tb := tool_button(i)
		var icon: ToolIcon = null
		if tb:
			n_buttons += 1
			for ch in tb.get_children():
				if ch is ToolIcon:
					icon = ch
		U.check(tb != null and tb.text == "" and icon != null, "%s button shows an icon, no text" % Hud.TOOL_NAMES[i])
		if tb == null or icon == null:
			continue
		U.check(icon.key_text == str(i) and icon.tool == i, "%s icon shows keybind %d" % [Hud.TOOL_NAMES[i], i])
		U.check(tb.size.x >= Hud.TOOL_BUTTON_SIZE.x and tb.size.y >= Hud.TOOL_BUTTON_SIZE.y and tb.size.y < 80 and icon.size.x >= 60,
			"%s button is compact, 64 px (%s)" % [Hud.TOOL_NAMES[i], tb.size])
		U.check(vp_rect.encloses(tb.get_global_rect()), "%s button is on screen (%s)" % [Hud.TOOL_NAMES[i], tb.get_global_rect()])
		U.check(("[%d]" % i) in tb.tooltip_text, "%s tooltip names the key: %s" % [Hud.TOOL_NAMES[i], tb.tooltip_text])
		U.check(tb.tooltip_text.length() > 30, "%s tooltip explains the tool: %s" % [Hud.TOOL_NAMES[i], tb.tooltip_text])
		await click_button(Hud.tool_button_name(i))
		U.check(main.controller.tool == i, "clicking the %s icon selects it" % Hud.TOOL_NAMES[i])
		await check_lit("after clicking %s" % Hud.TOOL_NAMES[i])
	U.check(n_buttons == Hud.toolbar_tools().size(), "the toolbar has a button for every tool (%d)" % n_buttons)
	await click_button(Hud.tool_button_name(BT.BULLDOZE))
	U.check(main.controller.tool == BT.SELECT, "clicking the active tool's icon puts it away")
	await check_lit("after clicking Bulldoze again")
	await click_button(Hud.tool_button_name(BT.STATION))
	await key(KEY_2)
	U.check(main.controller.tool == BT.SELECT, "a click then the same tool's key toggles it off")
	await check_lit("after click then key")
	await key(KEY_1)
	await click_button(Hud.tool_button_name(BT.STATION))
	U.check(main.controller.tool == BT.STATION, "a key then another tool's icon switches tools")
	await check_lit("after key then click")
	await click(root.get_viewport().get_visible_rect().size * 0.5, MOUSE_BUTTON_RIGHT)
	U.check(main.controller.tool == BT.SELECT, "right-click puts the tool away")
	await check_lit("after right-click")
	# With nothing selected, right-click turns on Bulldoze: red frame + icon at the pointer.
	U.check(not main.hud.info_visible(), "nothing is selected before the bulldoze right-click")
	var map_pt := to_screen(Hex.center(path[1]))
	await click(map_pt, MOUSE_BUTTON_RIGHT)
	U.check(main.controller.tool == BT.BULLDOZE, "right-click with nothing selected turns on Bulldoze")
	await check_lit("after right-click to bulldoze")
	await mouse_move(map_pt + Vector2(30, 10))
	await frames(2)
	var tc: ToolCursor = main.hud.tool_cursor
	U.check(tc.is_active() and tc.icon.visible and tc.icon.get_global_rect().position.distance_to(map_pt + Vector2(30, 10) + ToolCursor.ICON_OFFSET) < 2.0,
		"the bulldoze icon follows the mouse pointer (%s)" % tc.icon.get_global_rect())
	var cur_cols: int = await distinct_colors(Rect2i(tc.icon.get_global_rect()))
	U.check(cur_cols > 6, "the bulldoze cursor icon draws its picture (%d colours)" % cur_cols)
	await shot("bulldoze_mode_cursor")
	var bz: Rect2 = tc.banner_rect()
	var bz_vp: Vector2 = root.get_visible_rect().size
	U.check(Rect2(Vector2.ZERO, bz_vp).encloses(bz) and bz.size.y >= 60.0 and absf(bz.get_center().x - bz_vp.x * 0.5) < 2.0,
		"the bulldoze banner is big, centred and on screen: %s" % bz)
	U.check(bz.position.y >= main.hud.below_year() and bz.end.y <= main.hud._toolbar.get_global_rect().position.y,
		"the bulldoze banner sits between the year panel and the bottom strip")
	await shot("bulldoze_banner")
	await mouse_move(tool_button(BT.TRACK).get_global_rect().get_center())
	await frames(2)
	U.check(not tc.icon.visible, "the cursor icon hides over the UI")
	await click(map_pt, MOUSE_BUTTON_RIGHT)
	U.check(main.controller.tool == BT.SELECT and not tc.is_active(), "right-click again puts Bulldoze away")
	await use_tool(BT.TRACK)
	await mouse_move(to_screen(Hex.center(path[0])))
	await frames(2)
	for i in Hud.toolbar_tools():
		var inner := Rect2i(tool_button(i).get_global_rect().grow(-14))
		var n_col: int = await distinct_colors(inner)
		# Track is code-drawn (TrackTile.draw_rails, no texture to fail) in a few flat colours,
		# so it only has to beat a flat block (1-3 colours); sprite icons must show real detail.
		var min_cols := 3 if i == BT.TRACK else 8
		U.check(n_col > min_cols, "%s icon renders its picture, not a flat block (%d colours)" % [Hud.TOOL_NAMES[i], n_col])
	await _bottom_bar_checks()
	await shot("icon_toolbar")

	# --- a click lays a lone tile; dragging from it lays a linked line
	await use_tool(BT.TRACK)
	var spent0: int = main.economy.money
	var ghost: BuildGhost = main.controller.ghost
	await click_cell(path[0])
	U.check(main.screen_bob.is_active(), "placing track starts a screen bob")
	await frames(40)
	U.check(not main.screen_bob.is_active(), "the screen bob settles and hides again")
	await mouse_move(to_screen(Hex.center(path[1])))
	await frames(2)
	U.check(ghost.visible and ghost.kind == BuildGhost.Kind.TRACK and ghost.cell == path[1], "hovering a free tile shows a track hologram")
	U.check(ghost.dirs.is_empty(), "a click's hologram is a lone tile: it won't link to the track beside it")
	await shot("track_ghost_lone")
	await mouse_move(to_screen(Hex.center(path[0])))
	await frames(2)
	U.check(ghost.kind == BuildGhost.Kind.NONE, "no hologram over tiles that already have track")
	await drag_cells(path)
	var linked: bool = main.network.find_path(path[0], path[-1]).size() == path.size()
	U.check(linked, "dragging from the tile built a connected line (%d tiles, %s)" % [path.size(), GameData.format_money(spent0 - main.economy.money)])

	# --- stations (hologram first, then build)
	await click_button(Hud.tool_button_name(BuildController.Tool.STATION))
	await mouse_move(to_screen(Hex.center(path[0])))
	await frames(2)
	U.check(ghost.visible and ghost.kind == BuildGhost.Kind.STATION, "hovering track with Station shows a station hologram")
	var zoom: float = main.camera.zoom.x
	var st_px := to_screen(Hex.center(path[0]) + Station.SPRITE_OFFSET)
	var st_half := Vector2(30, 18) * zoom
	var ghost_cols: int = await distinct_colors(Rect2i(Rect2(st_px - st_half, st_half * 2.0)))
	U.check(ghost_cols > 8, "station hologram shows the sprite, not a white box (%d colours)" % ghost_cols)
	U.check(main.controller.station_cost_text(path[0]) == "$%d" % Config.integer("costs.station"),
		"the station hover shows just the cost, no 'serves' help text: " + main.controller.station_cost_text(path[0]))
	await shot("station_ghost")
	await click_cell(path[0])
	await frames(4)
	await shot("screen_bob_station")
	await click_cell(path[-1])
	U.check(main.stations.size() == 2, "clicked two stations onto the track")
	var sa: Station = main.stations[path[0]]
	U.check(is_equal_approx(sa._sprites[0].scale.x, Station.SPRITE_SCALE) and Station.SPRITE_SCALE > 0.72, "stations are drawn bigger (scale %.2f)" % Station.SPRITE_SCALE)
	await use_tool(BT.BULLDOZE)
	await mouse_move(to_screen(Hex.center(sa.cell)))
	await frames(2)
	U.check(ghost.kind == BuildGhost.Kind.REMOVE_STATION, "Bulldoze shows a red hologram of the station it would remove")
	U.check(main.controller.bulldoze_text(sa.cell).begins_with("Remove station +$"), "hover text says what bulldoze removes: " + main.controller.bulldoze_text(sa.cell))
	await shot("bulldoze_ghost")
	await no_tool()
	await frames(2)
	U.check(not ghost.visible, "no tool, no hologram")

	# --- town labels show numbers next to each resource
	var label: TownLabel = main.town_labels[0]
	label.refresh()
	var digits := label._numbers.values().all(func(l): return l.text.is_valid_int())
	U.check(label._numbers.size() == label.town.production.size() + label.town.demand.size() and digits,
		"town label shows a number for every resource (%d numbers)" % label._numbers.size())

	# --- top GUI: big countdown, short estimate line, details in the tooltip, urgency colours
	U.check("Next year: tax rises +$" in main.hud._year_panel.tooltip_text, "tax rise moved to the top bar tooltip: " + main.hud._year_panel.tooltip_text)
	U.check(main.hud._tax_label.text.begins_with("Tax due in "), "big countdown: " + main.hud._tax_label.text)
	U.check(main.hud._tax_amount_label.text.begins_with("Tax $"), "estimate line shows the tax: " + main.hud._tax_amount_label.text)
	U.check(not ("Bill" in main.hud._year_panel.tooltip_text) and "Tax at year end" in main.hud._year_panel.tooltip_text,
		"the top bar says Tax, never Bill: " + main.hud._year_panel.tooltip_text)
	U.check(main.hud._year_panel.size.y < 160.0, "top bar is short: %.0f px" % main.hud._year_panel.size.y)
	var keep_money: int = main.economy.money
	var keep_time: float = main.economy.year_time
	main.economy.money = 1000000
	main.economy.year_time = 0.0
	main.hud.update_top()
	U.check(main.hud.tax_color() == Hud.TAX_OK_COLOR, "countdown white with time to spare")
	main.economy.year_time = main.economy.year_seconds() - 20.0
	main.hud.update_top()
	U.check(main.hud.tax_color() == Hud.TAX_WARN_COLOR, "countdown yellow in the last 30 s")
	main.economy.year_time = main.economy.year_seconds() - 5.0
	main.hud.update_top()
	U.check(main.hud.tax_color() == Hud.TAX_DANGER_COLOR, "countdown red in the last 10 s")
	main.economy.year_time = 0.0
	main.economy.money = 0
	main.hud.update_top()
	U.check(main.hud.tax_color() == Hud.TAX_DANGER_COLOR and main.hud._year_fill.bg_color == Hud.TAX_DANGER_COLOR, "countdown and bar red when the bill can't be paid")
	await process_frame
	shot("top_bar_broke")
	main.economy.money = keep_money
	main.economy.year_time = keep_time
	main.hud.update_top()
	await process_frame
	shot("top_bar")

	# --- year clock waits for the first train (real start), then the countdown takes over
	main.controller.set_tool(BuildController.Tool.SELECT)
	main.economy.clock_started = false
	main.hud.update_top()
	await process_frame
	var wait_px: int = main.hud._tax_label.get_theme_font_size("font_size")
	U.check(main.hud._tax_label.text == Hud.WAIT_TEXT and main.hud.tax_color() == Hud.WAIT_COLOR,
		"top bar waits for the first train: " + main.hud._tax_label.text)
	U.check(wait_px < UiKit.size(Hud.TAX_FONT) and wait_px >= 19, "waiting text is smaller than the countdown (%d px)" % wait_px)
	U.check(main.hud._tax_label.get_global_rect().intersects(get_root().get_visible_rect()), "waiting text on screen")
	shot("top_bar_waiting")
	var yt_wait: float = main.economy.year_time
	for i in 30:
		await process_frame
	U.check(main.economy.year_time == yt_wait, "the year clock stands still before the first train")
	var wline: Array = U.straight_land(main, 3)
	U.build_path(main, wline)
	main.place_station(wline[0])
	main.place_station(wline[2])
	var wl: TrainLine = main.create_line([wline[0], wline[2]])
	U.check(wl != null and not main.economy.clock_started, "a line without a train doesn't start the year clock")
	U.check(main.buy_line_train(wl) != null and main.economy.clock_started, "buying the first train starts the year clock")
	await process_frame
	await process_frame
	U.check(main.hud._tax_label.text.begins_with("Tax due in ")
		and main.hud._tax_label.get_theme_font_size("font_size") == UiKit.size(Hud.TAX_FONT),
		"top bar shows the big countdown once the clock runs: " + main.hud._tax_label.text)
	main.delete_line(wl)
	for wc in wline:
		main.bulldoze(wc)

	# --- finances graph
	U.check(await click_button("FinancesButton"), "clicked Finances")
	U.check(main.hud.finance_panel.visible, "finance graph opened")
	await frames(3)
	var chart: FinanceChart = main.hud.finance_panel.chart
	var cr := chart.get_global_rect()
	await mouse_move(cr.position + Vector2(cr.size.x * 0.9, cr.size.y * 0.5))
	U.check(chart.hover_index >= 0, "hovering the chart selects a time bucket (%d)" % chart.hover_index)
	await frames(2)
	U.check(chart.hover_box.size.x >= chart.hover_text_width + 2 * 16 - 0.5, "the graph's hover box is padded (%.0f wide for %.0f px of text)" % [chart.hover_box.size.x, chart.hover_text_width])
	await shot("finances")
	await click_button("CloseFinances")
	U.check(not main.hud.finance_panel.visible, "finance graph closed")
	await key(KEY_F)
	U.check(main.hud.finance_panel.visible, "F opens the graph")
	await key(KEY_F)

	# --- bulldozing track bobs the screen the other way (lifts up)
	var junction: Vector2i = path[2]
	await look_at_cells([junction], 1.2)
	await use_tool(BT.BULLDOZE)
	await click_cell(junction)
	U.check(not main.network.has(junction), "bulldoze removed the track tile")
	U.check(main.screen_bob.pulse_directions().has(ScreenBob.REMOVE), "bulldozing bobs the other way (lifts up)")
	await frames(3)
	await shot("screen_bob_remove")

	# --- ocean track by clicking
	var shore := Vector2i(-1, -1)
	var sea := Vector2i(-1, -1)
	for i in main.world.terrain.size():
		var c := Hex.cell(i)
		if main.world.is_land(c) and not main.network.has(c):
			var wet := Hex.neighbors(c).filter(func(n): return main.world.terrain_at(n) == GameData.Terrain.WATER)
			if not wet.is_empty():
				shore = c
				sea = wet[0]
				break
	await look_at_cells([shore, sea], 1.0)
	await use_tool(BT.TRACK)
	await click_cell(shore)
	await mouse_move(to_screen(Hex.center(sea)))
	await shot("ocean_hover")
	var m0: int = main.economy.money
	await click_cell(sea)
	var ocean_cost := Config.integer("costs.track") + Config.integer("costs.ocean_track")
	U.check(main.network.has(sea) and m0 - main.economy.money == ocean_cost,
		"clicking the sea built ocean track (%s)" % GameData.format_money(m0 - main.economy.money))
	await mouse_button(to_screen(Hex.center(sea)), false)
	await shot("ocean_track")

	# --- track laid side by side stays apart until dragged from one line onto the other
	var rows: Array = U.parallel_rows(main, 4)
	U.check(rows.size() == 2, "found room for two side-by-side lines")
	if rows.size() == 2:
		var ra: Array = rows[0]
		var rb: Array = rows[1]
		await look_at_cells(ra + rb, 1.0)
		await use_tool(BT.TRACK)
		await drag_cells(ra)
		await drag_cells(rb)
		var built: bool = (ra + rb).all(func(c): return main.network.has(c))
		var touching := false
		for p in ra:
			for q in rb:
				touching = touching or main.network.has_edge(p, q)
		U.check(built and not touching, "two lines dragged side by side don't link")
		U.check(main.network.find_path(ra[0], rb[-1]).is_empty(), "no route between the side-by-side lines")
		await shot("parallel_track")
		var mj: int = main.economy.money
		await drag_cells([ra[1], rb[1]])
		U.check(main.network.has_edge(ra[1], rb[1]) and main.economy.money == mj,
			"dragging from one line onto the other joins them, free")
		U.check(not main.network.find_path(ra[0], rb[-1]).is_empty(), "the joined lines have a route")
		await shot("parallel_track_joined")

	# --- drag brush: wobbling near cell edges doesn't branch, fast sweeps stay connected
	var brows: Array = U.parallel_rows(main, 6)
	U.check(brows.size() == 2, "found room for the brush rows")
	if brows.size() == 2:
		var wa: Array = brows[0]
		var wb: Array = brows[1]
		await look_at_cells(wa + wb, 1.0)
		await use_tool(BT.TRACK)
		var n_w: int = main.network.tile_count()
		# Slow drag along row A, swinging 40 px up and down at each edge between centres
		# (on the centres themselves the wobble is 0).
		var a0: Vector2 = Hex.center(wa[0])
		var a_len: float = Hex.center(wa[-1]).x - a0.x
		await mouse_move(to_screen(a0))
		await mouse_button(to_screen(a0), true)
		var xw := 0.0
		var shot_taken := false
		while xw < a_len:
			xw = minf(xw + 12.0, a_len)
			await mouse_move(to_screen(a0 + Vector2(xw, 40.0 * sin(PI * xw / Hex.TILE_W))), true)
			if not shot_taken and xw > a_len * 0.5:
				shot_taken = true
				await shot("brush_drag")
		await mouse_button(to_screen(Hex.center(wa[-1])), false)
		var wa_ok: bool = wa.all(func(c): return main.network.has(c))
		var max_links := 0
		for c in wa:
			max_links = maxi(max_links, main.network.connected_dirs(c).size())
		U.check(wa_ok and main.network.tile_count() == n_w + wa.size() and max_links <= 2,
			"a wobbly slow drag laid only the row, no branches (%d new tiles, max links %d)" % [main.network.tile_count() - n_w, max_links])
		U.check(main.network.find_path(wa[0], wa[-1]).size() == wa.size(), "the wobbly row is one straight line")
		# Row B beside it, then bulldoze-drag the middle of row A with the same wobble.
		await drag_cells(wb)
		var n_b: int = main.network.tile_count()
		await use_tool(BT.BULLDOZE)
		var b0: Vector2 = Hex.center(wa[1])
		await mouse_move(to_screen(b0))
		await mouse_button(to_screen(b0), true)
		xw = 0.0
		var b_len: float = Hex.center(wa[3]).x - b0.x
		while xw < b_len:
			xw = minf(xw + 12.0, b_len)
			await mouse_move(to_screen(b0 + Vector2(xw, -40.0 * sin(PI * xw / Hex.TILE_W))), true)
		await mouse_button(to_screen(Hex.center(wa[3])), false)
		var gone: bool = [wa[1], wa[2], wa[3]].all(func(c): return not main.network.has(c))
		U.check(gone and main.network.tile_count() == n_b - 3 and wb.all(func(c): return main.network.has(c)),
			"a wobbly bulldoze drag removed only the 3 row tiles it crossed (%d removed)" % [n_b - main.network.tile_count()])
	# Fast diagonal sweep in two big jumps: the gaps fill in as one connected run.
	var diag: Array = []
	for y in range(8, Hex.H - 16):
		for x in range(8, Hex.W - 12):
			var dl := Hex.line(Vector2i(x, y), Vector2i(x + 3, y + 6))
			var dok := true
			for c in dl:
				dok = dok and main.world.is_land(c) and main.world.can_hold_track(c) and main.world.town_near(c) == null
				for q in Hex.neighbors(c) + [c]:
					dok = dok and not main.network.has(q) and not main.stations.has(q)
			if dok:
				diag = dl
				break
		if not diag.is_empty():
			break
	U.check(not diag.is_empty(), "found room for a diagonal sweep")
	if not diag.is_empty():
		await look_at_cells(diag, 1.0)
		await use_tool(BT.TRACK)
		var n_d: int = main.network.tile_count()
		var before_d: Dictionary = main.network.masks.duplicate()
		var d0: Vector2 = Hex.center(diag[0])
		await mouse_move(to_screen(d0))
		await mouse_button(to_screen(d0), true)
		await mouse_move(to_screen(Hex.center(diag[diag.size() / 2]) + Vector2(6, -6)), true)
		await mouse_move(to_screen(Hex.center(diag[-1]) + Vector2(-6, 6)), true)
		await mouse_button(to_screen(Hex.center(diag[-1])), false)
		var max_d := 0
		for c in main.network.masks:
			if not before_d.has(c):
				max_d = maxi(max_d, main.network.connected_dirs(c).size())
		U.check(not main.network.find_path(diag[0], diag[-1]).is_empty() and max_d <= 2,
			"a fast diagonal sweep laid one connected run (%d tiles, max links %d)" % [main.network.tile_count() - n_d, max_d])
		await shot("brush_fast_sweep")

	# --- camera, right-click cancel
	var cam0: Vector2 = main.camera.position
	await key(KEY_W, 20)
	U.check(main.camera.position.y < cam0.y - 50, "W pans the camera")
	var z0: float = main.camera.zoom.x
	var mid := root.get_viewport().get_visible_rect().size * 0.5
	await mouse_button(mid, true, MOUSE_BUTTON_WHEEL_DOWN)
	U.check(main.camera.zoom.x < z0, "wheel zooms out")
	await click(mid, MOUSE_BUTTON_RIGHT)
	U.check(main.controller.tool == BuildController.Tool.SELECT, "right-click puts the tool away")

	# --- middle-mouse drag pans (by the mouse movement, in world units) and builds nothing
	await use_tool(BT.TRACK)
	var n_before: int = main.network.tile_count()
	# Start from the middle of the map so the drag can't hit the camera's map clamp.
	main.camera.position = Vector2(Hex.W * Hex.TILE_W, Hex.H * Hex.ROW_H) * 0.5
	main.camera.force_update_scroll()
	await frames(1)
	var cam1: Vector2 = main.camera.position
	var zm: float = main.camera.zoom.x
	var from := mid + Vector2(-100, 0)
	var mev := InputEventMouseButton.new()
	mev.position = from
	mev.global_position = from
	mev.button_index = MOUSE_BUTTON_MIDDLE
	mev.pressed = true
	mev.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	Input.parse_input_event(mev)
	await frames(1)
	for i in 4:
		var mm := InputEventMouseMotion.new()
		mm.position = from + Vector2(40, 25) * (i + 1)
		mm.global_position = mm.position
		mm.relative = Vector2(40, 25)
		mm.button_mask = MOUSE_BUTTON_MASK_MIDDLE
		Input.parse_input_event(mm)
		await frames(1)
	var up := mev.duplicate()
	up.pressed = false
	up.button_mask = 0
	Input.parse_input_event(up)
	await frames(1)
	var moved: Vector2 = main.camera.position - cam1
	U.check(moved.distance_to(-Vector2(160, 100) / zm) < 2.0, "middle-drag moves the map with the mouse (%s)" % str(moved))
	U.check(main.network.tile_count() == n_before and not main.camera.middle_dragging, "middle-drag builds nothing and ends on release")
	await no_tool()

	# --- game speed buttons (in the bottom strip): click and Space, one lit, Paused state
	var bar: SpeedBar = main.hud.speed_bar
	U.check(main.hud._toolbar.get_global_rect().encloses(bar.get_global_rect()), "the speed buttons sit inside the bottom strip")
	for sp in [2.0, 4.0, 0.0, 1.0]:
		U.check(await click_button(SpeedBar.button_name(sp)), "clicked %s" % SpeedBar.button_name(sp))
		U.check(main.speed == sp and bar.lit_speeds() == [sp], "speed %s set by click, only its button lit (%s)" % [sp, str(bar.lit_speeds())])
		if sp == 0.0:
			U.check(bar.status_text() == "Paused", "the speed bar reports Paused (pause button lit alone)")
			await shot("speed_paused")
	await key(KEY_SPACE)
	U.check(main.speed == 0.0 and bar.lit_speeds() == [0.0], "Space pauses")
	await key(KEY_SPACE)
	U.check(main.speed == 1.0 and bar.lit_speeds() == [1.0], "Space resumes at the previous speed")
	# Tab cycles the speed (1 -> 2 -> 4 -> 1), even with a HUD button focused.
	var tab_seen := []
	for i in 3:
		await key(KEY_TAB)
		tab_seen.append(main.speed)
	U.check(tab_seen == [2.0, 4.0, 1.0] and bar.lit_speeds() == [1.0], "Tab cycles the lit speed 1 -> 2 -> 4 -> 1: %s" % [tab_seen])
	await key(KEY_SPACE)
	await key(KEY_TAB)
	U.check(main.speed == 2.0 and bar.lit_speeds() == [2.0], "Tab while paused resumes at the next speed")
	var fbtn := find_control(main.hud, func(c): return c.name == "FinancesButton") as Button
	U.check(await click_button("FinancesButton"), "clicked Finances before Tab")
	if fbtn and fbtn.focus_mode != Control.FOCUS_NONE:
		fbtn.grab_focus()
	var focus0 := root.get_viewport().gui_get_focus_owner()
	await key(KEY_TAB)
	U.check(main.speed == 4.0 and bar.lit_speeds() == [4.0], "Tab still changes speed with a HUD button focused")
	U.check(root.get_viewport().gui_get_focus_owner() == focus0, "Tab doesn't move keyboard focus between HUD buttons")
	await click_button("CloseFinances")
	main.set_speed(1.0)

	# --- bigger text everywhere (+6 px) and panels still fit on screen
	var small := []
	var walk := func(n: Node, f: Callable) -> void:
		if n is Label and n.name != "LastYear" and n.is_visible_in_tree() and n.text != "" and n.get_theme_font_size("font_size") < 19:
			small.append("%s=%d" % [n.text.left(20), n.get_theme_font_size("font_size")])
		for ch in n.get_children():
			f.call(ch, f)
	walk.call(main.hud, walk)
	U.check(small.is_empty(), "every HUD label is at least 19 px: %s" % str(small))
	main.toggle_finances()
	await shot("finances_big_text")
	main.toggle_finances()

	# --- train models: baked at start-up, every frame drawn (none blank)
	U.check(TrainViews.baked, "TrainViews baked the 3D train frames")
	var blank := []
	for sp in TrainViews.all_sprites():
		var fr: Array = TrainViews._frames.get(sp, [])
		if fr.size() != TrainViews.FRAMES:
			blank.append(sp.get_file())
			continue
		var img: Image = fr[0].atlas.get_image()
		for k in fr.size():
			var reg: Rect2i = Rect2i(fr[k].region)
			var opaque := 0
			for y in range(reg.position.y, reg.end.y, 4):
				for x in range(reg.position.x, reg.end.x, 4):
					if img.get_pixel(x, y).a > 0.5:
						opaque += 1
			if opaque < 20:
				blank.append("%s#%d" % [sp.get_file(), k])
	U.check(blank.is_empty(), "every model has %d non-blank frames: %s" % [TrainViews.FRAMES, str(blank)])

	# --- straight vertical track and its hologram
	var vrun: Array = U.find_run(main, [5, 4], 7)
	if vrun.size() == 7:
		U.build_path(main, vrun.slice(0, 6))
		await look_at_cells(vrun, 1.0)
		await use_tool(BT.TRACK)
		await mouse_move(to_screen(Hex.center(vrun[6])))
		await frames(2)
		U.check(ghost.visible and ghost.kind == BuildGhost.Kind.TRACK, "track hologram continues the vertical run")
		await shot("vertical_track_ghost")
		await no_tool()

	# --- year end dialog and bankruptcy (room for 2 new towns: the test map starts full)
	var cap0: int = Config.data["map"]["town_count"]
	Config.data["map"]["town_count"] = main.world.towns.size() + 2
	main.economy.totals["income"] = Config.integer("towns.income_per_town") * (main.towns_added + 2)
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await frames(3)
	U.check(paused and main.hud.dialog != null, "year end pauses with the report")
	var added: Array = main.new_towns.duplicate()
	U.check(not added.is_empty(), "new towns appeared at the year end (%d)" % added.size())
	var nt: Label = main.hud.dialog.find_child("NewTowns", true, false)
	U.check(nt != null and nt.is_visible_in_tree() and vp_rect.encloses(nt.get_global_rect())
		and vp_rect.encloses(main.hud.dialog.find_child("DialogButton", true, false).get_global_rect()),
		"the year report lists the new towns on screen, Continue still on screen: %s" % (nt.text if nt else "none"))
	await shot("year_dialog")
	var n_tiles: int = main.network.tile_count()
	await key(KEY_1)
	await click(Vector2(100, 450))
	U.check(main.network.tile_count() == n_tiles, "map ignores clicks while paused")
	U.check(await click_button("DialogButton"), "clicked Continue")
	await frames(2)
	# The new-towns dialog follows the report; the game stays paused until OK.
	var ntd: NewTownsDialog = main.hud.new_towns_dialog
	U.check(paused and main.economy.year == 2 and main.hud.dialog == null and ntd != null and ntd.is_visible_in_tree(),
		"after Continue the new-towns dialog shows and the game stays paused")
	U.check(ntd != null and ntd.rows.size() == added.size()
		and added.all(func(t): return ntd.rows.any(func(row): return (row.get_child(0) as Label).text == t.name)),
		"one row per new town: %d" % (ntd.rows.size() if ntd else 0))
	var ok_btn: Control = ntd.find_child("NewTownsOK", true, false) if ntd else null
	var dlg_ok := ok_btn != null and vp_rect.encloses(ok_btn.get_global_rect())
	for row in (ntd.rows if ntd else []):
		dlg_ok = dlg_ok and vp_rect.encloses(row.get_global_rect())
	for l in (ntd.find_children("*", "Label", true, false) if ntd else []):
		dlg_ok = dlg_ok and (l as Label).get_theme_font_size("font_size") >= 19
	U.check(dlg_ok, "the new-towns dialog, its rows and OK are on screen with text >= 19 px")
	U.check(main.hud.toast_text() == "", "no new-towns toast: '%s'" % main.hud.toast_text())
	await shot("new_towns_dialog")
	await click(Vector2(100, 450))
	U.check(paused and main.hud.new_towns_dialog != null, "clicking outside doesn't close the dialog")
	U.check(await click_button("NewTownsOK"), "clicked OK")
	await frames(2)
	U.check(not paused and main.hud.new_towns_dialog == null and main.economy.year == 2, "OK closes the dialog and resumes year 2")
	await look_at_cells([added[0].center], 0.7)
	var lbl: TownLabel = main.label_for(added[0])
	U.check(lbl != null and lbl.has_new_tag() and lbl.is_visible_in_tree(), "the new town's label shows a NEW tag")
	U.check(vp_rect.has_point(to_screen(Hex.center(added[0].center))), "the new town is on screen when looked at")
	await shot("new_town_label")
	Config.data["map"]["town_count"] = cap0
	main.economy.money = 0
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await frames(3)
	U.check(main.economy.game_over, "unable to pay -> game over")
	U.check(await click_button("DialogButton"), "clicked Start a new game")
	await frames(5)
	var fresh = root.get_node_or_null("Main")
	U.check(fresh != null and fresh != main and fresh.economy.year == 1 and not paused, "a fresh game loaded")
	# Lost game: the real click never leads to the new-towns dialog (old or new scene).
	U.check(fresh != null and fresh.hud.new_towns_dialog == null and fresh.new_towns.is_empty(),
		"no new-towns dialog after losing")
	await process_frame
	var stray := root.find_children("*", "", true, false).filter(func(nd): return nd is NewTownsDialog)
	U.check(stray.is_empty(), "no new-towns dialog anywhere a frame later (%d)" % stray.size())
	# The fresh game is a real start: only the starting towns, all framed by the camera.
	U.check(fresh.world.towns.size() == Config.integer("towns.start_count"), "a new game starts with %d towns" % fresh.world.towns.size())
	var top: float = fresh.hud.below_year()
	var shown := true
	for st: Town in fresh.world.towns:
		var sp: Vector2 = root.get_viewport().get_canvas_transform() * Hex.center(st.center)
		shown = shown and vp_rect.grow(-40).has_point(sp) and sp.y > top
	U.check(shown, "every starting town is on screen below the top bars at the start (zoom %.2f)" % fresh.camera.zoom.x)
	await shot("start_towns")
	U.finish(self)


## The bottom strip: one flat row of buttons (tools | ? | speeds), no text label, every
## button explained by a tooltip, fully on screen at 1600x900 and at 1280x720.
func _bottom_bar_checks() -> void:
	var bar: Control = main.hud._toolbar
	var bar_r := bar.get_global_rect()
	U.check(bar_r.size.y < 100.0, "the bottom strip is flat: %.0f px tall" % bar_r.size.y)
	var buttons: Array[Button] = []
	var texts := []
	var collect := func(n: Node, f: Callable) -> void:
		if n is Button and n.is_visible_in_tree():
			buttons.append(n)
		elif n is Label and n.is_visible_in_tree() and n.text != "":
			texts.append(n.text)
		for ch in n.get_children():
			f.call(ch, f)
	collect.call(bar, collect)
	var money_text: String = main.hud._money_label.text
	U.check(texts == [money_text], "the only text in the bottom strip is the money: %s" % str(texts))
	var cy := bar_r.get_center().y
	var one_row := true
	var tips_ok := true
	for b in buttons:
		one_row = one_row and absf(b.get_global_rect().get_center().y - cy) < 4.0
		tips_ok = tips_ok and b.tooltip_text.strip_edges() != ""
	U.check(buttons.size() == 1 + Hud.toolbar_tools().size() + 1 + 1 + Config.value("speed.steps").size(), "strip holds Finances, the tools, ?, pause and the speeds (%d buttons)" % buttons.size())
	# Money and Finances sit at the left end of the strip, before the first tool.
	var money_r: Rect2 = main.hud._money_label.get_global_rect()
	var fin_btn := find_control(main.hud, func(n): return n is Button and n.name == "FinancesButton") as Button
	var first_tool := find_control(main.hud, func(n): return n is Button and n.name == Hud.tool_button_name(BuildController.Tool.TRACK)) as Button
	U.check(fin_btn != null and first_tool != null, "Finances and Track buttons found")
	if fin_btn and first_tool:
		var tool_x := first_tool.get_global_rect().position.x
		U.check(bar_r.encloses(money_r) and money_r.end.x <= tool_x, "money is in the strip, left of the tools (%s)" % money_r)
		U.check(bar_r.encloses(fin_btn.get_global_rect()) and fin_btn.get_global_rect().end.x <= tool_x,
			"Finances is in the strip, left of the tools")
		U.check(money_r.position.x < fin_btn.get_global_rect().position.x, "money comes before the Finances button")
		U.check("Finances [F]" in fin_btn.tooltip_text, "Finances tooltip names its key: " + fin_btn.tooltip_text)
	U.check(main.hud._money_label.get_theme_font_size("font_size") >= 19, "money text is readable")
	# Nothing money-related is left at the top-left.
	var top_left := Rect2(0, 0, 420, 140)
	var stray := find_control(main.hud, func(n): return n is Control and n.is_visible_in_tree() \
		and not bar.is_ancestor_of(n) and top_left.encloses(n.get_global_rect()) \
		and ((n is Label and n.text == money_text) or (n is TextureRect and n.texture and "dollar" in n.texture.resource_path) \
			or (n is Button and n.name == "FinancesButton")))
	U.check(stray == null, "no money panel left at the top-left (%s)" % (stray.name if stray else "none"))
	U.check(one_row, "every bottom-strip button sits in one row")
	U.check(tips_ok, "every bottom-strip button has a tooltip")
	for sp in [0.0] + Config.value("speed.steps"):
		var sb := find_control(main.hud, func(n): return n.name == SpeedBar.button_name(float(sp)))
		U.check(sb != null and bar_r.encloses(sb.get_global_rect()), "%s is inside the strip" % SpeedBar.button_name(float(sp)))
	var help := find_control(main.hud, func(n): return n is Button and n.name == "ControlsHelp") as Button
	var tip := help.tooltip_text if help else ""
	U.check(help != null and help.text == "?" and bar_r.encloses(help.get_global_rect()), "the ? help button is in the strip")
	U.check("Tab" in tip and "Space" in tip and "F:" in tip and "Esc" in tip and "WASD" in tip and "zoom" in tip,
		"the ? tooltip lists the controls: " + tip.replace("\n", " | "))
	U.check(root.get_viewport().get_visible_rect().encloses(bar_r), "the strip is on screen at %s" % root.get_viewport().get_visible_rect().size)
	await shot("bottom_bar")
	# Smaller window: the strip still fits.
	var win := root.get_window()
	var old_size := win.size
	win.size = Vector2i(1280, 720)
	await frames(4)
	var vr := root.get_viewport().get_visible_rect()
	U.check(vr.encloses(bar.get_global_rect()), "the strip is on screen at %s (%s)" % [vr.size, bar.get_global_rect()])
	await shot("bottom_bar_1280")
	win.size = old_size
	await frames(4)
