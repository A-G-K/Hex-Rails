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
	var top := 300.0  # under the year panel and the stop-picking banner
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
	U.check("one-way" in main.hud.hint_text() and "flip" in main.hud.hint_text(), "bottom help text explains signs: " + main.hud.hint_text())
	await shot("sign_help")
	await key(KEY_4)
	U.check(main.controller.tool == BT.SELECT, "pressing the active tool's key puts it away")
	await check_lit("after key 4 again")
	U.check("Pick a tool" in main.hud.hint_text(), "with no tool, the hint explains selecting: " + main.hud.hint_text())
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
		U.check(tb.size.x >= Hud.TOOL_BUTTON_SIZE.x and tb.size.y >= Hud.TOOL_BUTTON_SIZE.y and icon.size.x >= 80,
			"%s button is big (%s)" % [Hud.TOOL_NAMES[i], tb.size])
		U.check(vp_rect.encloses(tb.get_global_rect()), "%s button is on screen (%s)" % [Hud.TOOL_NAMES[i], tb.get_global_rect()])
		U.check(("[%d]" % i) in tb.tooltip_text, "%s tooltip names the key: %s" % [Hud.TOOL_NAMES[i], tb.tooltip_text])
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
	var help_l := find_control(main.hud, func(n): return n.name == "ControlsHelp")
	var bar_r: Rect2 = tool_button(BT.TRACK).get_parent().get_parent().get_parent().get_global_rect() if tool_button(BT.TRACK) else Rect2()
	U.check(help_l != null and bar_r.encloses(help_l.get_global_rect()) and vp_rect.encloses(bar_r),
		"controls help sits inside the toolbar, which is fully on screen (%s)" % bar_r)
	await shot("icon_toolbar")

	# --- click tiles to lay track; they auto-connect
	await use_tool(BT.TRACK)
	var spent0: int = main.economy.money
	var ghost: BuildGhost = main.controller.ghost
	await click_cell(path[0])
	U.check(main.screen_bob.is_active(), "placing track starts a screen bob")
	await frames(40)
	U.check(not main.screen_bob.is_active(), "the screen bob settles and hides again")
	await mouse_move(to_screen(Hex.center(path[1])))
	await frames(2)
	var link_dir := Hex.dir_between(path[1], path[0])
	U.check(ghost.visible and ghost.kind == BuildGhost.Kind.TRACK and ghost.cell == path[1], "hovering a free tile shows a track hologram")
	U.check(link_dir in ghost.dirs, "the hologram shows the link to the existing track")
	await shot("track_ghost_joins")
	await mouse_move(to_screen(Hex.center(path[0])))
	await frames(2)
	U.check(ghost.kind == BuildGhost.Kind.NONE, "no hologram over tiles that already have track")
	for c in path.slice(1):
		await click_cell(c)
	var linked: bool = main.network.find_path(path[0], path[-1]).size() == path.size()
	U.check(linked, "clicking each tile built a connected line (%d tiles, %s)" % [path.size(), GameData.format_money(spent0 - main.economy.money)])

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
	U.check(banner.visible and "stop A" in banner.title_text() and "1 of 2" in banner._sub.text,
		"a banner at the top asks for stop A (1 of 2): " + banner.title_text())
	U.check(vp_rect.encloses(banner.get_global_rect()) and not banner.get_global_rect().intersects(main.hud._info.get_global_rect()),
		"the banner is on screen and clear of the train panel (%s)" % banner.get_global_rect())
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
	U.check(dlg != null and dlg.current_stop() == 0, "the cargo setup dialog opens on stop A")
	var panel: TrainPanel = main.hud.info_content
	U.check(t.picks_up_nothing() and panel._empty_warning.is_visible_in_tree(), "nothing is picked up yet, and the panel warns about it")
	if dlg == null:
		U.finish(self)
		return
	var dr: Rect2 = dlg.get_global_rect()
	U.check(vp_rect.encloses(dr) and not dr.intersects(main.hud._info.get_global_rect()) and not dr.intersects(main.hud._toolbar.get_global_rect()),
		"the setup dialog is on screen, clear of the train panel and the toolbar (%s)" % dr)
	var pick_t: Button = find_control(dlg, func(n): return n.name == "pickup_0_%d" % r)
	var drop_t: Button = find_control(dlg, func(n): return n.name == "dropoff_0_%d" % r)
	U.check(pick_t != null and drop_t != null and pick_t.get_meta("on_color") == UiKit.PICKUP_COLOR and drop_t.get_meta("on_color") == UiKit.DROPOFF_COLOR
		and (pick_t.get_theme_stylebox("pressed") as StyleBoxFlat).bg_color != (drop_t.get_theme_stylebox("pressed") as StyleBoxFlat).bg_color,
		"each good has a green Pick up and an orange Drop off button")
	U.check(pick_t != null and drop_t != null and absf(pick_t.get_global_rect().get_center().y - drop_t.get_global_rect().get_center().y) < 2.0
		and not pick_t.disabled and drop_t.disabled, "the two buttons sit side by side; A can pick %s up but can't drop it off yet" % GameData.res_name(r))
	var n_rows := 0
	var last_y := -1.0
	var stacked := true
	for ch in dlg.list().get_children():
		if ch is PanelContainer:
			n_rows += 1
			stacked = stacked and ch.get_global_rect().position.y > last_y
			last_y = ch.get_global_rect().position.y
	U.check(n_rows == t.cargo_options(0).size() and n_rows < GameData.res_count() and stacked,
		"the list is vertical and shows only stop A's %d goods, not all %d" % [n_rows, GameData.res_count()])
	U.check("aboard ×0" in dlg.list().aboard_text(r), "each row shows how much is aboard: " + dlg.list().aboard_text(r))
	await shot("cargo_setup_stop_A")

	# --- choose what to pick up and drop off, by clicking in the dialog
	U.check(await click_button("pickup_0_%d" % r), "clicked Pick up for %s at A" % GameData.res_name(r))
	await frames(3)
	var others: Array = t.pickup_options(0).filter(func(x): return x != r)
	if not others.is_empty():
		await click_button("pickup_0_%d" % others[0])
		await frames(3)
		U.check(t.stop_resources(0, Train.PICKUP).size() == 2, "picked a second resource")
		await click_button("pickup_0_%d" % others[0])
		await frames(3)
	U.check(t.stop_resources(0, Train.PICKUP) == [r], "clicking again removes it: A picks up only %s" % GameData.res_name(r))
	U.check(await click_button("SetupNext"), "clicked Next")
	await frames(4)
	U.check(main.hud.cargo_setup == dlg and dlg.current_stop() == 1, "the dialog moves on to stop B")
	var drop_b: Button = find_control(dlg, func(n): return n.name == "dropoff_1_%d" % r)
	U.check(drop_b != null and not drop_b.disabled, "B offers %s to drop off, because A picks it up" % GameData.res_name(r))
	U.check(await click_button("dropoff_1_%d" % r), "clicked Drop off for %s at B" % GameData.res_name(r))
	await frames(3)
	U.check(t.stop_resources(1, Train.DROPOFF) == [r], "B drops off %s" % GameData.res_name(r))
	await shot("cargo_setup_stop_B")
	U.check(await click_button("SetupNext"), "clicked Done")
	await frames(3)
	U.check(main.hud.cargo_setup == null, "Done closes the dialog")
	U.check("Route ready" in main.hud.toast_text(), "and says the route is ready: " + main.hud.toast_text())
	U.check(not panel._empty_warning.is_visible_in_tree(), "warning goes away once something is picked up")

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
	await check_info_clear("with stop A's cargo list open")
	await shot("train_panel")
	await click_button("Cargo0")
	await frames(3)

	# --- Add route can be cancelled; then add a third stop; mode and delete buttons
	var mid_cell: Vector2i = path[path.size() / 2 + 1]
	await use_tool(BT.STATION)
	await click_cell(mid_cell)
	await no_tool()
	var sw: Station = main.stations.get(mid_cell)
	main.select_train(t)
	await frames(3)
	var add_b: Button = find_control(main.hud, func(n): return n.name == "AddRoute")
	U.check(add_b != null and add_b.size.y >= UiKit.BIG_BUTTON_H and add_b.get_meta("accent") == UiKit.ADD_COLOR, "Add route is a big green button")
	U.check(await click_button("AddRoute"), "clicked Add route")
	U.check(main.controller.pick_train == t, "Add route waits for a station click")
	await frames(4)
	var cancel_b: Button = find_control(main.hud, func(n): return n.name == "CancelPick")
	U.check(cancel_b != null and cancel_b.size.y >= UiKit.BIG_BUTTON_H and main.hud._info_scroll.get_global_rect().encloses(cancel_b.get_global_rect()),
		"Cancel adding is a big button, scrolled into view")
	await shot("adding_route")
	U.check(await click_button("CancelPick"), "clicked Cancel adding")
	await frames(2)
	U.check(main.controller.pick_train == null and t.stops.size() == 2, "cancelling adds no stop")
	await click_cell(mid_cell)
	U.check(t.stops.size() == 2, "after cancelling, clicking a station doesn't add it")
	main.select_train(t)
	await frames(3)
	await click_button("AddRoute")
	await frames(2)
	U.check(main.hud.pick_banner.visible and " of " not in main.hud.pick_banner._sub.text, "Add route shows the banner for one stop")
	U.check(await click_button("CancelPickBanner"), "clicked the banner's Cancel")
	await frames(2)
	U.check(main.controller.pick_train == null and not main.hud.pick_banner.visible, "the banner's Cancel stops picking")
	await click_button("AddRoute")
	await click_cell(mid_cell)
	U.check(t.stops.size() == 3 and t.stops[2]["station"] == sw, "third stop added by clicking a station")
	await frames(3)
	if t.stops[2]["mode"] == Train.StopMode.STOP:
		U.check(main.hud.cargo_setup != null and main.hud.cargo_setup.current_stop() == 2, "the setup dialog opens for the new stop")
		U.check(await click_button("SetupSkip"), "clicked Skip")
		await frames(2)
	U.check(main.hud.cargo_setup == null, "no setup dialog left open")
	var mode_before: int = t.stops[2]["mode"]
	await frames(3)
	await click_button("Mode2")
	U.check(t.stops[2]["mode"] == (mode_before + 1) % 2, "mode button toggles the stop (%s)" % Train.MODE_NAMES[t.stops[2]["mode"]])
	await shot("three_stops")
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

	# --- town labels show numbers next to each resource
	var label: TownLabel = main.town_labels[0]
	label.refresh()
	var digits := label._numbers.values().all(func(l): return l.text.is_valid_int())
	U.check(label._numbers.size() == label.town.production.size() + label.town.demand.size() and digits,
		"town label shows a number for every resource (%d numbers)" % label._numbers.size())

	# --- top GUI shows next year's tax rise
	U.check("Next year: tax rises +$" in main.hud._rise_label.text, "top bar shows the tax rise: " + main.hud._rise_label.text)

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

	# --- game speed bar (bottom-right): click and Space, one lit, Paused tag
	var bar: SpeedBar = main.hud.speed_bar
	var bar_rect: Rect2 = bar.get_global_rect()
	var tb_rect: Rect2 = main.hud._toolbar.get_global_rect()
	U.check(vp_rect.encloses(bar_rect) and not bar_rect.intersects(tb_rect), "speed bar is on screen and clear of the toolbar")
	U.check(bar_rect.end.x > vp_rect.size.x - 40 and bar_rect.end.y > vp_rect.size.y - 40, "speed bar sits in the bottom-right corner")
	for sp in [2.0, 4.0, 0.0, 1.0]:
		U.check(await click_button(SpeedBar.button_name(sp)), "clicked %s" % SpeedBar.button_name(sp))
		U.check(main.speed == sp and bar.lit_speeds() == [sp], "speed %s set by click, only its button lit (%s)" % [sp, str(bar.lit_speeds())])
		if sp == 0.0:
			U.check(bar.status_text() == "Paused", "Paused shown on the speed bar")
			await shot("speed_paused")
	await key(KEY_SPACE)
	U.check(main.speed == 0.0 and bar.lit_speeds() == [0.0], "Space pauses")
	await key(KEY_SPACE)
	U.check(main.speed == 1.0 and bar.lit_speeds() == [1.0], "Space resumes at the previous speed")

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
		U.check(main.hud.info_visible() and vp_rect.encloses(info.get_global_rect()) and not info.get_global_rect().intersects(bar_rect),
			"train panel fits on screen, clear of the speed bar")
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
		for c in vrun.slice(0, 6):
			main.place_track(c)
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
		for c in drun:
			main.place_track(c)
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

	# --- year end dialog and bankruptcy
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await frames(3)
	U.check(paused and main.hud.dialog != null, "year end pauses with the report")
	await shot("year_dialog")
	var n_tiles: int = main.network.tile_count()
	await key(KEY_1)
	await click(Vector2(100, 450))
	U.check(main.network.tile_count() == n_tiles, "map ignores clicks while paused")
	U.check(await click_button("DialogButton"), "clicked Continue")
	await frames(2)
	U.check(not paused and main.economy.year == 2, "resumed in year 2")
	main.economy.money = 0
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await frames(3)
	U.check(main.economy.game_over, "unable to pay -> game over")
	U.check(await click_button("DialogButton"), "clicked Start a new game")
	await frames(5)
	var fresh = root.get_node_or_null("Main")
	U.check(fresh != null and fresh != main and fresh.economy.year == 1 and not paused, "a fresh game loaded")
	U.finish(self)
