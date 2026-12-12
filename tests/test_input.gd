extends SceneTree
## Drives the game with real input events (mouse, keyboard, GUI buttons) and saves
## screenshots. Needs a display:
##   xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . --display-driver x11 --rendering-driver opengl3 -s tests/test_input.gd
## Set SHOT=<dir> to save screenshots.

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
	var r: int = route["res"]
	await look_at_cells(path)

	# --- tools: number keys toggle a tool on and off; no tool = select mode
	var BT := BuildController.Tool
	U.check(main.controller.tool == BT.SELECT and main.hud.lit_tools().is_empty(), "the game starts with no tool and no button lit")
	await key(KEY_1)
	U.check(main.controller.tool == BT.TRACK, "key 1 selects Track")
	await check_lit("after key 1")
	await key(KEY_4)
	U.check(main.controller.tool == BT.SIGN, "key 4 selects Sign")
	await check_lit("after key 4")
	var sign_tip := tool_button(BT.SIGN).tooltip_text if tool_button(BT.SIGN) else ""
	U.check("one-way" in sign_tip and "turn" in sign_tip, "the Sign button's tooltip explains signs: " + sign_tip)
	await key(KEY_4)
	U.check(main.controller.tool == BT.SELECT, "pressing the active tool's key puts it away")
	await check_lit("after key 4 again")
	var help_btn := find_control(main.hud, func(n): return n is Button and n.name == "ControlsHelp") as Button
	U.check(help_btn != null and help_btn.tooltip_text.begins_with("Click a train, town or station"),
		"the ? tooltip starts with what a click does with no tool")
	await key(KEY_5)
	await key(KEY_ESCAPE)
	U.check(main.controller.tool == BT.SELECT, "Esc puts the tool away")
	await check_lit("after Esc")

	# --- icon toolbar: 5 big icon buttons (no Select), keybind number in the corner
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
	U.check(n_buttons == 5, "the toolbar has 5 tool buttons (%d)" % n_buttons)
	await click_button(Hud.tool_button_name(BT.BULLDOZE))
	U.check(main.controller.tool == BT.SELECT, "clicking the active tool's icon puts it away")
	await check_lit("after clicking Bulldoze again")
	await click_button(Hud.tool_button_name(BT.STATION))
	await key(KEY_2)
	U.check(main.controller.tool == BT.SELECT, "a click then the same tool's key toggles it off")
	await check_lit("after click then key")
	await key(KEY_1)
	await click_button(Hud.tool_button_name(BT.TRAIN))
	U.check(main.controller.tool == BT.TRAIN, "a key then another tool's icon switches tools")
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
	var sb: Station = main.stations[path[-1]]
	U.check(is_equal_approx(sa._sprite.scale.x, Station.SPRITE_SCALE) and Station.SPRITE_SCALE > 0.72, "stations are drawn bigger (scale %.2f)" % Station.SPRITE_SCALE)
	await use_tool(BT.BULLDOZE)
	await mouse_move(to_screen(Hex.center(sa.cell)))
	await frames(2)
	U.check(ghost.kind == BuildGhost.Kind.REMOVE_STATION, "Bulldoze shows a red hologram of the station it would remove")
	U.check(main.controller.bulldoze_text(sa.cell).begins_with("Remove station +$"), "hover text says what bulldoze removes: " + main.controller.bulldoze_text(sa.cell))
	await shot("bulldoze_ghost")
	await use_tool(BT.TRAIN)
	await mouse_move(to_screen(Hex.center(path[path.size() / 2])))
	await frames(2)
	U.check(ghost.kind == BuildGhost.Kind.TRAIN, "Train tool shows a train hologram on track")
	await no_tool()
	await frames(2)
	U.check(not ghost.visible, "no tool, no hologram")

	# --- place a train: it immediately asks for stops A and B
	await use_tool(BT.TRAIN)
	await click_cell(path[path.size() / 2])
	U.check(main.controller.tool == BT.SELECT, "placing a train puts the Train tool away")
	await check_lit("after placing a train")
	var t: Train = main.trains[0] if main.trains.size() > 0 else null
	U.check(t != null and main.controller.pick_train == t, "placing a train starts picking its stops")
	var banner: PickBanner = main.hud.pick_banner
	await frames(3)
	U.check(not main.hud.info_visible() and main.selected_train == t and main.setup_train == t,
		"while the new train is set up, its panel stays hidden (the train is still selected)")
	U.check(banner.visible and "stop A" in banner.title_text() and "1 of 2" in banner._sub.text,
		"a banner at the top asks for stop A (1 of 2): " + banner.title_text())
	var br: Rect2 = banner.get_global_rect()
	U.check(vp_rect.encloses(br) and absf(br.get_center().x - vp_rect.size.x * 0.5) < 4.0,
		"the banner is on screen and centred (%s)" % br)
	U.check(br.position.y >= main.hud.below_year() - 1.0, "the banner sits below the year panel")
	var cancel_banner: Button = find_control(main.hud, func(n): return n.name == "CancelPickBanner")
	U.check(cancel_banner != null and cancel_banner.get_meta("accent") == UiKit.CANCEL_COLOR, "the banner has a red Cancel button")
	await shot("train_placed_pick_A")
	await click(to_screen(Hex.center(path[1])), MOUSE_BUTTON_RIGHT)
	U.check(main.controller.pick_train == t and main.controller.tool == BT.SELECT, "right-click doesn't cancel picking (nor turn on Bulldoze)")
	await key(KEY_ESCAPE)
	U.check(main.controller.pick_train == t and banner.visible, "Esc doesn't cancel picking either")
	await click_cell(sa.cell)
	U.check("stop B" in banner.title_text() and "2 of 2" in banner._sub.text, "then the banner asks for stop B: " + banner.title_text())
	await click_cell(sb.cell)
	U.check(t.stops.size() == 2 and t.stops[0]["station"] == sa and t.stops[1]["station"] == sb, "clicking two stations set stops A and B")
	U.check(main.controller.pick_train == null and not banner.visible, "picking ends after B and the banner goes")
	await frames(4)
	var dlg: RouteCargoDialog = main.hud.cargo_setup
	U.check(dlg != null and dlg.row_count() == 2, "the setup screen opens with a row for every stop (A and B)")
	U.check(not main.hud.info_visible(), "the train panel is still hidden during the cargo setup")
	if dlg == null:
		U.finish(self)
		return
	await frames(3)
	var dr: Rect2 = dlg.get_global_rect()
	U.check(vp_rect.encloses(dr) and not dr.intersects(main.hud._toolbar.get_global_rect()) and dr.position.y >= main.hud.below_year() - 1.0,
		"the setup screen is on screen, below the year panel and above the toolbar (%s)" % dr)
	U.check(absf(dr.get_center().x - vp_rect.size.x * 0.5) < 4.0, "the setup screen is centred (%s)" % dr)
	U.check(dlg.row(0).get_global_rect().position.y < dlg.row(1).get_global_rect().position.y, "one row per stop, in route order, stacked")
	U.check(["SetupNothing", "SetupBack", "SetupSkip"].all(func(nm): return find_control(dlg, func(n): return n.name == nm) == null),
		"no Nothing here / Back / Close step buttons any more")
	var done_b: Button = find_control(dlg, func(n): return n.name == "SetupDone")
	var add_stop_b: Button = find_control(dlg, func(n): return n.name == "SetupAddStop")
	U.check(done_b != null and add_stop_b != null and done_b.size.y >= UiKit.BIG_BUTTON_H and add_stop_b.size.y >= UiKit.BIG_BUTTON_H
		and add_stop_b.text.contains("Add stop"), "big Add stop and Done buttons at the bottom")
	var pick_t: CargoIconToggle = dlg.toggle(Train.PICKUP, 0, r)
	var drop_bt: CargoIconToggle = dlg.toggle(Train.DROPOFF, 1, r)
	U.check(pick_t != null and drop_bt != null and pick_t.get_meta("on_color") == UiKit.PICKUP_COLOR and drop_bt.get_meta("on_color") == UiKit.DROPOFF_COLOR,
		"A offers %s to pick up (green) and B to drop off (orange)" % GameData.res_name(r))
	var pflow: Control = find_control(dlg, func(n): return n.name == "pickup_flow_0")
	var dflow: Control = find_control(dlg, func(n): return n.name == "dropoff_flow_0")
	U.check(pflow is HFlowContainer and dflow is HFlowContainer and pflow.get_global_rect().position.x < dflow.get_global_rect().position.x
		and dlg.row(0).get_global_rect().position.x < pflow.get_global_rect().position.x,
		"left to right: the station, the pick-up icons, the drop-off icons (wrapping flows)")
	if RouteCargoDialog.SHOW_ALL_GOODS:
		var n_res := GameData.res_count()
		var counts_ok := true
		for fi in 2:
			for fk in [Train.PICKUP, Train.DROPOFF]:
				var fl: Control = find_control(dlg, func(n): return n.name == "%s_flow_%d" % [fk, fi])
				counts_ok = counts_ok and fl != null and fl.get_children().filter(func(c): return c is CargoIconToggle).size() == n_res
		U.check(counts_ok, "every STOP row shows all %d resources in both flows (for now)" % n_res)
	sa.town.stock[r] = 0.0
	sb.town.demand[r] = 10.0
	dlg.refresh()
	await frames(2)
	U.check(pick_t != null and pick_t.badge_text() == "0", "a pick-up icon shows its count even when it's 0: '%s'" % (pick_t.badge_text() if pick_t else ""))
	var all_numbers := true
	var all_on_screen := true
	for key in dlg._toggles:
		var tg: CargoIconToggle = dlg._toggles[key]
		if tg.kind == Train.PICKUP:
			all_numbers = all_numbers and tg.badge_text().is_valid_int()
		var tr: Rect2 = tg.get_global_rect()
		all_on_screen = all_on_screen and tr.position.x >= dr.position.x and tr.end.x <= dr.end.x  # rows may scroll vertically
	U.check(all_numbers, "every pick-up icon shows a number")
	U.check(all_on_screen, "every icon sits inside the setup screen's width (the flows wrap)")
	U.check(drop_bt != null and drop_bt.badge_text() == "wanted", "a drop-off icon B's town wants says 'wanted'")
	await shot("cargo_setup_all")
	# Smaller window: still on screen and centred.
	var swin := root.get_window()
	var s_old := swin.size
	swin.size = Vector2i(1280, 720)
	await frames(3)
	main.hud.relayout_cargo_setup()
	await frames(4)
	var svr := root.get_viewport().get_visible_rect()
	U.check(svr.encloses(main.hud.cargo_setup.get_global_rect()), "the setup screen fits at %s (%s)" % [svr.size, main.hud.cargo_setup.get_global_rect()])
	await shot("cargo_setup_1280")
	swin.size = s_old
	await frames(3)
	main.hud.relayout_cargo_setup()
	await frames(4)

	# --- clicking icons toggles them and stays on the screen
	U.check(await click_button("pickup_0_%d" % r), "clicked %s to pick up at A" % GameData.res_name(r))
	await frames(3)
	U.check(t.stop_resources(0, Train.PICKUP) == [r] and main.hud.cargo_setup == dlg and pick_t.button_pressed,
		"A picks up %s and the setup screen stays open" % GameData.res_name(r))
	U.check(await click_button("dropoff_1_%d" % r), "clicked %s to drop off at B" % GameData.res_name(r))
	await frames(3)
	U.check(t.stop_resources(1, Train.DROPOFF) == [r] and main.hud.cargo_setup == dlg, "B drops off %s; still open" % GameData.res_name(r))

	# --- Add stop on the setup screen: picking hides it, Cancel brings it back unchanged
	U.check(await click_button("SetupAddStop"), "clicked Add stop on the setup screen")
	await frames(4)
	U.check(main.hud.cargo_setup == null and main.controller.pick_train == t and main.hud.pick_banner.visible and not main.hud.info_visible(),
		"Add stop hides the screen and asks for a station")
	U.check(await click_button("CancelPickBanner"), "clicked the banner's Cancel")
	await frames(4)
	dlg = main.hud.cargo_setup
	U.check(dlg != null and dlg.row_count() == 2 and t.stops.size() == 2 and t.stop_resources(0, Train.PICKUP) == [r],
		"Cancel brings the setup screen back unchanged")
	U.check(await click_button("SetupDone"), "clicked Done")
	await frames(4)
	U.check(main.hud.cargo_setup == null, "Done closes the setup screen")
	U.check("Route ready" in main.hud.toast_text(), "and says the route is ready: " + main.hud.toast_text())
	U.check(main.setup_train == null and main.hud.info_visible() and main.hud.info_content is TrainPanel and main.hud.info_content.train == t,
		"setup is over: the train panel opens")
	var panel: TrainPanel = main.hud.info_content
	U.check(not panel._empty_warning.is_visible_in_tree(), "no empty-train warning once something is picked up")
	await check_info_clear("after the cargo setup")

	# --- TEMP: the train panel's "Setup screen (temp)" button opens the setup screen
	U.check(find_control(main.hud, func(n): return n.name == "OpenSetup") != null, "the train panel has the temporary OpenSetup button")
	U.check(await click_button("OpenSetup"), "clicked Setup screen (temp)")
	await frames(4)
	var temp_dlg: RouteCargoDialog = main.hud.cargo_setup
	U.check(temp_dlg != null and temp_dlg.is_visible_in_tree() and temp_dlg.row_count() == t.stops.size(),
		"it opens the setup screen with every stop")
	var temp_vp: Vector2 = root.get_visible_rect().size
	var temp_r: Rect2 = temp_dlg.get_global_rect() if temp_dlg else Rect2()
	U.check(absf(temp_r.get_center().x - temp_vp.x * 0.5) < 4.0 and Rect2(Vector2.ZERO, temp_vp).encloses(temp_r),
		"centred and on screen: %s" % temp_r)
	U.check(not main.hud.info_visible() and main.setup_train == t, "the train panel hides while it is open")
	await shot("setup_from_panel")
	U.check(await click_button("SetupDone"), "clicked Done")
	await frames(4)
	U.check(main.hud.cargo_setup == null and main.setup_train == null and main.hud.info_visible()
		and main.hud.info_content is TrainPanel and main.hud.info_content.train == t, "Done brings the train panel back")
	panel = main.hud.info_content

	# --- the train panel's Cargo button opens the same vertical list
	var cargo0: Button = find_control(main.hud, func(n): return n.name == "Cargo0")
	U.check(await click_button("Cargo0"), "opened stop A's cargo in the train panel")
	await frames(4)
	cargo0 = find_control(main.hud, func(n): return n.name == "Cargo0")
	U.check(cargo0 != null and cargo0.size.y >= UiKit.BIG_BUTTON_H and cargo0.get_meta("accent") == UiKit.CARGO_COLOR and cargo0.get_meta("lit"),
		"Cargo is a big amber button, lit while its list is open")
	var scroll_r: Rect2 = main.hud._info_scroll.get_global_rect()
	U.check(panel._open_editor is CargoList and scroll_r.intersects(panel._open_editor.get_global_rect()), "the open cargo list is scrolled into view")
	var panel_pick: Button = find_control(panel, func(n): return n.name == "pickup_0_%d" % r)
	U.check(panel_pick != null and panel_pick.button_pressed, "the panel's list shows A picking up %s" % GameData.res_name(r))
	var panel_drop: Button = find_control(panel, func(n): return n.name == "dropoff_0_%d" % r)
	U.check(panel_drop != null and not panel_drop.disabled and not panel_pick.disabled, "both buttons are enabled in the panel: the player decides")
	await check_info_clear("with stop A's cargo list open")
	await shot("train_panel")
	await click_button("Cargo0")
	await frames(3)

	# --- Add stop can be cancelled; then add a third stop; mode and delete buttons
	var mid_cell: Vector2i = path[path.size() / 2 + 1]
	await use_tool(BT.STATION)
	await click_cell(mid_cell)
	await no_tool()
	var sw: Station = main.stations.get(mid_cell)
	main.select_train(t)
	await frames(3)
	var add_b: Button = find_control(main.hud, func(n): return n.name == "AddStop")
	U.check(add_b != null and add_b.size.y >= UiKit.BIG_BUTTON_H and add_b.get_meta("accent") == UiKit.ADD_COLOR and "Add stop" in add_b.text,
		"the panel's Add stop is a big green button")
	U.check(find_control(main.hud, func(n): return n.name == "AddRoute") == null, "no 'Add route' button any more")
	U.check(await click_button("AddStop"), "clicked Add stop")
	U.check(main.controller.pick_train == t, "Add stop waits for a station click")
	await frames(4)
	U.check(not main.hud.info_visible() and main.selected_train == t, "Add stop hides the train panel while picking (the train stays selected)")
	U.check(find_control(main.hud, func(n): return n.name == "CancelPick") == null, "there's no Cancel adding button any more")
	var br2: Rect2 = main.hud.pick_banner.get_global_rect()
	U.check(main.hud.pick_banner.visible and " of " not in main.hud.pick_banner._sub.text and absf(br2.get_center().x - vp_rect.size.x * 0.5) < 4.0,
		"Add stop shows the centred banner for one stop")
	await shot("adding_stop")
	U.check(await click_button("CancelPickBanner"), "clicked the banner's Cancel")
	await frames(3)
	U.check(main.controller.pick_train == null and t.stops.size() == 2 and not main.hud.pick_banner.visible, "the banner's Cancel adds no stop")
	U.check(main.hud.info_visible() and main.hud.info_content is TrainPanel, "and the train panel comes back")
	await no_tool()
	main.deselect()
	await click_cell(mid_cell)
	U.check(t.stops.size() == 2, "after cancelling, clicking a station doesn't add it")
	main.select_train(t)
	await frames(3)
	await click_button("AddStop")
	await click_cell(mid_cell)
	U.check(t.stops.size() == 3 and t.stops[2]["station"] == sw, "third stop added by clicking a station")
	await frames(4)
	var dlg3: RouteCargoDialog = main.hud.cargo_setup
	U.check(dlg3 != null and dlg3.row_count() == 3 and not main.hud.info_visible(),
		"the setup screen opens again with all 3 stops (the new one included), panel hidden")
	# Add stop from the setup screen, then a real station click: one more row.
	U.check(await click_button("SetupAddStop"), "clicked the setup screen's Add stop")
	await frames(4)
	U.check(main.hud.cargo_setup == null and main.controller.pick_train == t and main.hud.pick_banner.visible, "picking a fourth stop")
	await click_cell(sb.cell)
	await frames(4)
	dlg3 = main.hud.cargo_setup
	U.check(t.stops.size() == 4 and dlg3 != null and dlg3.row_count() == 4,
		"the station click adds a stop and the setup screen comes back with 4 rows")
	await shot("cargo_setup_add_stop")
	if dlg3 != null:
		U.check(await click_button("SetupDone"), "clicked Done")
		await frames(4)
	if t.stops.size() == 4:
		main.remove_stop(t, 3)
		await frames(3)
	U.check(main.hud.cargo_setup == null and main.hud.info_visible(), "no setup dialog left open; the panel is back")
	var mode_before: int = t.stops[2]["mode"]
	await frames(3)
	await click_button("Mode2")
	U.check(t.stops[2]["mode"] == (mode_before + 1) % 2, "mode button toggles the stop (%s)" % Train.MODE_NAMES[t.stops[2]["mode"]])
	await shot("three_stops")
	# --- a pass-through stop swaps cargo too: Cargo button in the panel, icons in the setup screen
	if t.stops[2]["mode"] != Train.StopMode.PASS:
		await click_button("Mode2")
		await frames(3)
	U.check(t.stops[2]["mode"] == Train.StopMode.PASS, "stop C is now Pass")
	U.check(find_control(main.hud, func(n): return n.name == "Cargo2") != null
		and find_control(main.hud, func(n): return n.name == "PassNote2") != null,
		"a Pass stop's card has a Cargo button and the 'passes through' note")
	U.check(await click_button("OpenSetup"), "opened the setup screen from the panel")
	await frames(4)
	var pdlg: RouteCargoDialog = main.hud.cargo_setup
	U.check(pdlg != null and pdlg.row_count() == 3, "setup screen with 3 rows")
	if pdlg != null:
		var n_res := GameData.res_count()
		var pick_n := 0
		var drop_n := 0
		for r2 in n_res:
			if pdlg.toggle(Train.PICKUP, 2, r2) != null:
				pick_n += 1
			if pdlg.toggle(Train.DROPOFF, 2, r2) != null:
				drop_n += 1
		U.check(pick_n == n_res and drop_n == n_res, "the Pass row shows every good in both groups (%d / %d of %d)" % [pick_n, drop_n, n_res])
		U.check(find_control(pdlg, func(n): return n.name == "PassLabel2") != null, "the Pass row keeps its 'passes through' label")
		var pick_r: int = 0
		var had: bool = t.stops[2]["pickup"].has(pick_r)
		U.check(await click_button("pickup_2_%d" % pick_r), "clicked a pick-up icon on the Pass row")
		await frames(3)
		U.check(t.stops[2]["pickup"].has(pick_r) != had and main.hud.cargo_setup == pdlg, "the Pass row's toggle works and the screen stays open")
		await shot("setup_pass_row")
		await click_button("pickup_2_%d" % pick_r)  # put it back
		await frames(2)
		U.check(await click_button("SetupDone"), "clicked Done")
		await frames(4)
	await frames(3)
	await click_button("Delete2")
	await frames(2)
	U.check(t.stops.size() == 2, "delete button removes the stop")

	# --- let it deliver: bubble + sound + station bob + cargo badge
	route["from"].stock[r] = 60.0
	route["to"].demand[r] = 25.0
	var income0: int = main.economy.totals["income"]
	var bobbed := [false]
	var badge_seen := [false]
	var got_badge: bool = await U.run_until(self, func():
		bobbed[0] = bobbed[0] or sa.is_bobbing() or sb.is_bobbing()
		return r in t.badge_resources() and t.state == Train.State.MOVING and t.progress > 0.5, 60 * 60)
	if got_badge:
		badge_seen[0] = true
		Engine.time_scale = 0.0
		main.camera.position = t.position
		main.camera.set_zoom_level(1.5)
		main.camera.force_update_scroll()
		await shot("train_cargo_badge")
		Engine.time_scale = 1.0
	U.check(badge_seen[0], "the train shows a %s icon while carrying it" % GameData.res_name(r))
	U.check(not got_badge or t.badge_entries()[0][1] > 0, "the badge shows how many are aboard: %s" % str(t.badge_entries()))
	var ok: bool = await U.run_until(self, func():
		bobbed[0] = bobbed[0] or sa.is_bobbing() or sb.is_bobbing()
		return main.economy.totals["income"] > income0, 60 * 90)
	U.check(ok, "train delivered and earned %s" % GameData.format_money(main.economy.totals["income"] - income0))
	U.check(main.fx.get_child_count() > 0 and main.sfx.is_playing("cash"), "money bubble and cash sound")
	U.check(bobbed[0], "a station bobbed during loading/unloading")
	# Heading up-right: the train must be upright (never vertically flipped).
	var up_right: bool = await U.run_until(self, func():
		if t.state != Train.State.MOVING or t.next_cell.x < 0 or t.progress < 0.3:
			return false
		var d := Hex.center(t.next_cell) - Hex.center(t.cell)
		return d.x > 1.0 and d.y < -1.0, 60 * 60)
	if up_right:
		Engine.time_scale = 0.0
		main.camera.position = t.position
		main.camera.set_zoom_level(1.6)
		main.camera.force_update_scroll()
		await shot("train_heading_up_right")
		Engine.time_scale = 1.0
		var fi := TrainViews.frame_index(t._heading)
		U.check(t._sprite.texture == TrainViews.frame(t._sprite.get_meta("art"), t._heading) and fi >= 18 and fi < 24
			and not t._sprite.flip_h and not t._sprite.flip_v and t._cars.all(func(c): return not c.flip_v),
			"heading up-right the train shows its front-first 3D frame (%d), upright" % fi)
	else:
		print("  (route has no up-right segment on this map)")
	# A station's stored goods show on the map.
	Cargo.add(sb.storage, r, 42, sa.cell)
	var other_r := (r + 1) % GameData.res_count()
	Cargo.add(sb.storage, other_r, 7, sa.cell)
	sb.refresh_label()
	U.check(sb.shown_contents().get(r, 0) >= 42 and sb.shown_contents().get(other_r, 0) == 7, "station shows its stored goods as icons with counts")
	await look_at_cells([sb.cell], 1.0)
	await shot("delivery")

	await _train_list_checks()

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
	U.check(main.hud._year_label.text.begins_with("Year ") and main.hud._year_label.is_visible_in_tree()
		and main.hud._year_label.global_position.y < main.hud._tax_label.global_position.y
		and main.hud._year_label.get_theme_font_size("font_size") < main.hud._tax_label.get_theme_font_size("font_size"),
		"small '%s' always shown at the top of the year panel, above the countdown" % main.hud._year_label.text)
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
	await _estimate_line_checks()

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
	await click_button(Hud.tool_button_name(BuildController.Tool.TRAIN))
	await click_cell(wline[1])
	U.check(main.economy.clock_started, "placing a train with the real Train tool starts the year clock")
	main.controller.cancel_pick()
	await process_frame
	await process_frame
	U.check(main.hud._tax_label.text.begins_with("Tax due in ")
		and main.hud._tax_label.get_theme_font_size("font_size") == UiKit.size(Hud.TAX_FONT),
		"top bar shows the big countdown once the clock runs: " + main.hud._tax_label.text)
	for wt in main.trains.duplicate():
		if wt.cell == wline[1]:
			main.sell_train(wt)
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

	# --- one-way sign: place and flip by clicking
	var junction: Vector2i = path[2]
	await look_at_cells([junction], 1.2)
	await use_tool(BT.SIGN)
	await mouse_move(to_screen(Hex.center(junction)))
	await frames(2)
	var predicted_dir: int = main.network.next_sign_dir(junction)
	U.check(ghost.kind == BuildGhost.Kind.SIGN and ghost.sign_dir == predicted_dir, "sign hologram points where the click will set it")
	await check_info_clear("with the Sign tool's two-line hint")
	await shot("sign_ghost")
	await click_cell(junction)
	U.check(main.network.signs.has(junction), "clicking a track tile placed a sign")
	var d1: int = main.network.signs[junction]
	U.check(d1 == predicted_dir, "the sign matches its hologram")
	await shot("sign_placed")
	# Close-up of the signal: green lamp with the arrow over a dim red lamp.
	var sign_zoom: float = main.camera.zoom.x
	var sign_pos: Vector2 = main.camera.position
	main.camera.position = Hex.center(junction)
	main.camera.set_zoom_level(CameraRig.MAX_ZOOM)
	await frames(3)
	await shot("sign_signal_closeup")
	main.camera.position = sign_pos
	main.camera.set_zoom_level(sign_zoom)
	await frames(2)
	await click_cell(junction)
	U.check(main.network.signs[junction] != d1, "clicking the sign flips its direction")
	await shot("sign_flipped")
	await use_tool(BT.BULLDOZE)
	await click_cell(junction)
	U.check(not main.network.signs.has(junction), "bulldoze removed the sign")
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
		if n is Label and n.is_visible_in_tree() and n.text != "" and n.get_theme_font_size("font_size") < 19:
			small.append("%s=%d" % [n.text.left(20), n.get_theme_font_size("font_size")])
		for ch in n.get_children():
			f.call(ch, f)
	walk.call(main.hud, walk)
	U.check(small.is_empty(), "every HUD label is at least 19 px: %s" % str(small))
	if not main.trains.is_empty():
		main.select_train(main.trains[0])
		await frames(3)
		var info: Control = main.hud._info
		U.check(main.hud.info_visible() and vp_rect.encloses(info.get_global_rect()) and not info.get_global_rect().intersects(main.hud._toolbar.get_global_rect()),
			"train panel fits on screen, clear of the bottom strip")
		await shot("train_panel_big_text")
		main.deselect()
	main.toggle_finances()
	await shot("finances_big_text")
	main.toggle_finances()

	# --- trains from the 3D models: baked at start-up, every frame drawn (none blank)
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
	U.check(await distinct_colors(Rect2i(tool_button(BT.TRAIN).get_global_rect())) > 8, "Train tool icon draws the 3D locomotive")

	# --- straight vertical track, its hologram, a train on it, and NE / NW facing
	var vrun: Array = U.find_run(main, [5, 4], 7)
	if vrun.size() == 7:
		U.build_path(main, vrun.slice(0, 6))
		var vs0: Station = main.place_station(vrun[0])
		var vs1: Station = main.place_station(vrun[5])
		await look_at_cells(vrun, 1.0)
		await use_tool(BT.TRACK)
		await mouse_move(to_screen(Hex.center(vrun[6])))
		await frames(2)
		U.check(ghost.visible and ghost.kind == BuildGhost.Kind.TRACK, "track hologram continues the vertical run")
		await shot("vertical_track_ghost")
		await no_tool()
		var vt: Train = main.place_train(vrun[2])
		main.controller.cancel_pick()
		main.add_stop(vt, vs1)
		main.add_stop(vt, vs0)
		await U.run_until(self, func(): return vt.state == Train.State.MOVING and vt.speed > 20.0, 600)
		await frames(10)
		U.check(main.network.track_bob_at(vt.position) > 0.99, "rails sag under the train on screen")
		U.check(vt._sprite.texture == TrainViews.frame(vt._sprite.get_meta("art"), vt._heading) and TrainViews.frame_index(vt._heading) in [6, 18],
			"train on the vertical run uses the straight up/down frame (%d)" % TrainViews.frame_index(vt._heading))
		main.camera.position = vt.position
		main.camera.set_zoom_level(1.4)
		main.camera.force_update_scroll()
		await shot("vertical_train_sag")
		main.sell_train(vt)
	for dirs in [[1], [2]]:
		var drun: Array = U.find_run(main, dirs, 6)
		if drun.size() != 6:
			continue
		U.build_path(main, drun)
		var d0: Station = main.place_station(drun[0])
		var d1s: Station = main.place_station(drun[-1])
		var dt: Train = main.place_train(drun[1])
		main.controller.cancel_pick()
		main.add_stop(dt, d1s)
		main.add_stop(dt, d0)
		await U.run_until(self, func(): return dt.state == Train.State.MOVING and drun.find(dt.cell) >= 3, 1200)
		var art: String = dt._sprite.get_meta("art", "")
		U.check(dt._sprite.texture == TrainViews.frame(art, dt._heading) and not dt._sprite.flip_h,
			"train heading %s shows its 3D frame %d, front first" % ["NE" if dirs[0] == 1 else "NW", TrainViews.frame_index(dt._heading)])
		U.check(dt._cars.all(func(c): return not c.visible or c.texture == TrainViews.frame(c.get_meta("art"), c.get_meta("dir"))),
			"carriages show 3D frames too")
		main.camera.position = dt.position
		main.camera.set_zoom_level(1.4)
		main.camera.force_update_scroll()
		await shot("train_heading_%s" % ("NE" if dirs[0] == 1 else "NW"))
		main.sell_train(dt)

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
	U.check(buttons.size() == 1 + 5 + 1 + 1 + Config.value("speed.steps").size(), "strip holds Finances, 5 tools, ?, pause and the speeds (%d buttons)" % buttons.size())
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


## The bottom-left train list: placed above the strip, one row per train, a real click on a
## row glides the camera to the train and opens its panel, the wheel over it doesn't zoom,
## it collapses, and it fits at 1280x720.
func _train_list_checks() -> void:
	main.deselect()
	main.hud.refresh_info()
	await frames(3)
	var tl: TrainList = main.hud.train_list
	var vr := root.get_viewport().get_visible_rect()
	var r := tl.get_global_rect()
	U.check(tl.visible and tl.row_count() == main.trains.size() and tl.row_count() > 0,
		"train list shows one row per train (%d)" % tl.row_count())
	U.check(absf(r.position.x) <= 1.0 and absf(r.end.y - vr.end.y) <= 1.0 and vr.encloses(r),
		"train list sits flush in the screen's bottom-left corner (%s, screen bottom %.0f)" % [r, vr.end.y])
	U.check(tl.get_parent() == main.hud._toolbar.get_parent() and tl.get_index() > main.hud._toolbar.get_index(),
		"train list draws above the bottom strip (later in tree order)")
	U.check(r.position.y >= main.hud.below_year(), "train list stays below the year panel (top %.0f)" % r.position.y)
	var small := 0
	for lbl in tl.find_children("*", "Label", true, false):
		if lbl.is_visible_in_tree() and lbl.get_theme_font_size("font_size") < 19:
			small += 1
	U.check(small == 0, "train list text is at least 19 px (%d smaller)" % small)
	await shot("train_list")
	# A real click on a row: the camera glides to the train and its panel opens.
	var t: Train = main.trains[0]
	main.camera.position = Vector2.ZERO
	await frames(2)
	U.check(await click_button(TrainList.row_name(t)), "clicked the train's row")
	await frames(int(Config.num("camera.focus_seconds") * 60.0) + 10)
	var on_screen := to_screen(t.position)
	U.check(vr.grow(-150).has_point(on_screen), "the clicked train is in view after the glide (%s)" % on_screen)
	U.check(main.selected_train == t and main.hud.info_content is TrainPanel and main.hud.info_content.train == t,
		"clicking the row opens the train's panel")
	await shot("train_list_focus")
	# The wheel over the list doesn't zoom the map.
	var z0: float = main.camera.zoom.x
	var wp := tl.get_global_rect().get_center()
	await mouse_move(wp)
	for b in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var ev := InputEventMouseButton.new()
		ev.position = wp
		ev.global_position = wp
		ev.button_index = b
		ev.pressed = true
		Input.parse_input_event(ev)
		await frames(2)
	U.check(is_equal_approx(main.camera.zoom.x, z0), "the mouse wheel over the train list doesn't zoom the map")
	main.deselect()
	# Collapse and expand.
	var h0: float = tl.get_global_rect().size.y
	U.check(await click_button("TrainListToggle"), "clicked the collapse toggle")
	await frames(3)
	var rc := tl.get_global_rect()
	U.check(tl.collapsed and rc.size.y < h0 and absf(rc.end.y - r.end.y) < 2.0, "collapsing shrinks the list to its header, still on the screen's bottom edge")
	U.check(await click_button("TrainListToggle"), "clicked the toggle again")
	await frames(3)
	U.check(not tl.collapsed and tl.row_for(t).is_visible_in_tree(), "expanding shows the rows again")
	# Smaller window: still bottom-left, above the strip, on screen.
	var win := root.get_window()
	var old_size := win.size
	win.size = Vector2i(1280, 720)
	await frames(4)
	main.hud.relayout_train_list()
	await frames(3)
	var vr2 := root.get_viewport().get_visible_rect()
	var r2 := tl.get_global_rect()
	U.check(vr2.encloses(r2) and absf(r2.position.x) <= 1.0 and absf(r2.end.y - vr2.end.y) <= 1.0,
		"train list fits at 1280x720, flush in the screen's bottom-left corner (%s)" % r2)
	U.check(r2.position.y >= main.hud.below_year(), "at 1280x720 the train list stays below the year panel")
	await shot("train_list_1280")
	win.size = old_size
	await frames(4)
	main.hud.relayout_train_list()
	await frames(2)


## The top bar's estimate line "Earn ~$X · Tax $Y · ▲ +$Z": green ▲ when the year's projected
## earnings beat the tax, red v when not, "estimating…" early, only the Tax while the clock
## waits; Tax always red; the panel stays short and fits at 1280x720. Runs on a throwaway
## Economy swapped in for main.economy (only the HUD reads it here) and restores the real one.
func _estimate_line_checks() -> void:
	var real_eco: Economy = main.economy
	var hud: Hud = main.hud
	var e := Economy.new()
	e.clock_started = true
	main.economy = e
	# Too early: "estimating…", no verdict.
	e.advance(5.0)
	hud.update_top()
	var tx: Array = hud.estimate_texts()
	U.check(tx[0] == "Earn estimating…" and tx[1].begins_with("Tax $") and tx[2] == "",
		"estimate line waits for data: %s" % [tx])
	# Rich year: green ▲.
	e.advance(Config.num("economy.estimate_min_seconds") + 10.0)
	e.earn(20000, 10)
	hud.update_top()
	tx = hud.estimate_texts()
	U.check(tx[0].begins_with("Earn ~$") and tx[2].begins_with("▲ +$") and hud.profit_color() == Hud.MONEY_OK_COLOR,
		"a profitable year shows a green ▲: %s" % [tx])
	U.check(hud._tax_amount_label.get_theme_color("font_color") == Hud.TAX_AMOUNT_COLOR, "Tax is red")
	U.check("Earning ~$" in hud._year_panel.tooltip_text and "after tax" in hud._year_panel.tooltip_text,
		"tooltip has the earning rate and year-end money: " + hud._year_panel.tooltip_text)
	await process_frame
	U.check(hud._year_panel.size.y < 160.0, "top bar still short with the estimate: %.0f px" % hud._year_panel.size.y)
	U.check(root.get_viewport().get_visible_rect().encloses(hud._year_panel.get_global_rect()), "estimate line on screen")
	await shot("top_bar_estimate")
	var win := root.get_window()
	var old_size := win.size
	win.size = Vector2i(1280, 720)
	await frames(4)
	var vr := root.get_viewport().get_visible_rect()
	U.check(vr.encloses(hud._year_panel.get_global_rect()), "top bar with the estimate fits at 1280x720 (%s)" % hud._year_panel.get_global_rect())
	await shot("top_bar_estimate_1280")
	win.size = old_size
	await frames(4)
	# Poor year: red v.
	var e2 := Economy.new()
	e2.clock_started = true
	main.economy = e2
	e2.advance(Config.num("economy.estimate_min_seconds") + 10.0)
	e2.earn(1, 1)
	hud.update_top()
	tx = hud.estimate_texts()
	U.check(tx[2].begins_with("▼ -$") and hud.profit_color() == Hud.TAX_DANGER_COLOR,
		"a losing year shows a red ▼: %s" % [tx])
	U.check(hud._tax_amount_label.get_theme_color("font_color") == Hud.TAX_AMOUNT_COLOR, "Tax stays red")
	await process_frame
	await shot("top_bar_estimate_loss")
	# Clock waiting for the first train: only the Tax.
	e2.clock_started = false
	hud.update_top()
	tx = hud.estimate_texts()
	U.check(tx[0] == "" and tx[1].begins_with("Tax $") and tx[2] == "", "while waiting only the Tax shows: %s" % [tx])
	main.economy = real_eco
	hud.update_top()
	await process_frame
