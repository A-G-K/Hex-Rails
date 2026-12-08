extends SceneTree
## Drives the game with real input events (mouse, keyboard, GUI buttons) and saves
## screenshots. Needs a display:
##   xvfb-run -a -s "-screen 0 1600x900x24" godot --path . --display-driver x11 --rendering-driver opengl3 -s tests/test_input.gd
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
	await click(b.get_global_rect().get_center())
	return true


func look_at_cells(cells: Array, max_zoom := 0.8) -> void:
	var r := Rect2(Hex.center(cells[0]), Vector2.ZERO)
	for c in cells:
		r = r.expand(Hex.center(c))
	var vp := root.get_viewport().get_visible_rect().size
	var z := clampf(minf((vp.x - 800) / maxf(r.size.x, 1.0), (vp.y - 420) / maxf(r.size.y, 1.0)), 0.25, max_zoom)
	main.camera.set_zoom_level(z)
	main.camera.position = r.get_center() + Vector2(120, 0) / z
	main.camera.force_update_scroll()
	await frames(2)


func _initialize() -> void:
	main = U.start_game(self)
	await frames(5)
	main.economy.money = 60000
	main.economy.year_time = -1.0e6

	var route: Dictionary = U.find_trade_route(main, 14, 6)
	var path: Array = route["path"]
	var r: int = route["res"]
	await look_at_cells(path)

	# --- tools: keys and the toolbar; sign help text
	await key(KEY_2)
	U.check(main.controller.tool == BuildController.Tool.TRACK, "key 2 selects Track")
	await key(KEY_5)
	U.check(main.controller.tool == BuildController.Tool.SIGN, "key 5 selects Sign")
	U.check("one-way" in main.hud.hint_text() and "flip" in main.hud.hint_text(), "bottom help text explains signs: " + main.hud.hint_text())
	await shot("sign_help")
	await click_button("6 Bulldoze")
	U.check(main.controller.tool == BuildController.Tool.BULLDOZE, "toolbar button selects Bulldoze")

	# --- click tiles to lay track; they auto-connect
	await key(KEY_2)
	var spent0: int = main.economy.money
	for c in path:
		await click_cell(c)
	var linked: bool = main.network.find_path(path[0], path[-1]).size() == path.size()
	U.check(linked, "clicking each tile built a connected line (%d tiles, %s)" % [path.size(), GameData.format_money(spent0 - main.economy.money)])

	# --- stations
	await click_button("3 Station")
	await click_cell(path[0])
	await click_cell(path[-1])
	U.check(main.stations.size() == 2, "clicked two stations onto the track")
	var sa: Station = main.stations[path[0]]
	var sb: Station = main.stations[path[-1]]

	# --- place a train: it immediately asks for stops A and B
	await key(KEY_4)
	await click_cell(path[path.size() / 2])
	var t: Train = main.trains[0] if main.trains.size() > 0 else null
	U.check(t != null and main.controller.pick_train == t, "placing a train starts picking its stops")
	U.check("stop A" in main.hud.toast_text(), "the game tells the player to set stop A: " + main.hud.toast_text())
	await shot("train_placed_pick_A")
	await click_cell(sa.cell)
	U.check("stop B" in main.hud.toast_text(), "then asks for stop B: " + main.hud.toast_text())
	await click_cell(sb.cell)
	U.check(t.stops.size() == 2 and t.stops[0]["station"] == sa and t.stops[1]["station"] == sb, "clicking two stations set stops A and B")
	U.check(main.controller.pick_train == null, "picking ends after B")
	U.check("choose what to pick up" in main.hud.toast_text(), "then asks the player to choose cargo: " + main.hud.toast_text())
	await frames(3)
	var panel: TrainPanel = main.hud.info_content
	U.check(panel.editing == 0, "stop A's cargo lists open automatically")
	U.check(t.picks_up_nothing() and panel._empty_warning.is_visible_in_tree(), "nothing is picked up yet, and the panel warns about it")
	await shot("pick_cargo_prompt")

	# --- choose what to pick up and drop off, by clicking
	U.check(await click_button("pickup_0_%d" % r), "clicked %s in A's pick-up list" % GameData.res_name(r))
	await frames(3)
	var other_r := (r + 1) % GameData.res_count()
	await click_button("pickup_0_%d" % other_r)
	await frames(3)
	U.check(t.stop_resources(0, Train.PICKUP).size() == 2, "picked a second resource")
	await click_button("pickup_0_%d" % other_r)
	await frames(3)
	U.check(t.stop_resources(0, Train.PICKUP) == [r], "clicking again removes it: A picks up only %s" % GameData.res_name(r))
	U.check(await click_button("Cargo1"), "opened stop B's cargo lists")
	await frames(3)
	U.check(await click_button("dropoff_1_%d" % r), "clicked %s in B's drop-off list" % GameData.res_name(r))
	await frames(3)
	U.check(t.stop_resources(1, Train.DROPOFF) == [r], "B drops off %s" % GameData.res_name(r))
	U.check(not panel._empty_warning.is_visible_in_tree(), "warning goes away once something is picked up")
	await shot("train_panel")

	# --- Add route can be cancelled; then add a third stop; mode and delete buttons
	var mid_cell: Vector2i = path[path.size() / 2 + 1]
	await key(KEY_3)
	await click_cell(mid_cell)
	await key(KEY_1)
	var sw: Station = main.stations.get(mid_cell)
	main.select_train(t)
	await frames(3)
	U.check(await click_button("AddRoute"), "clicked Add route")
	U.check(main.controller.pick_train == t, "Add route waits for a station click")
	await frames(2)
	await shot("adding_route")
	U.check(await click_button("CancelPick"), "clicked Cancel adding")
	await frames(2)
	U.check(main.controller.pick_train == null and t.stops.size() == 2, "cancelling adds no stop")
	await click_cell(mid_cell)
	U.check(t.stops.size() == 2, "after cancelling, clicking a station doesn't add it")
	main.select_train(t)
	await frames(3)
	await click_button("AddRoute")
	await click_cell(mid_cell)
	U.check(t.stops.size() == 3 and t.stops[2]["station"] == sw, "third stop added by clicking a station")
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
		U.check(t._sprite.flip_h and not t._sprite.flip_v and t._cars.all(func(c): return not c.flip_v),
			"heading up-right the train faces right and is upright")
	else:
		print("  (route has no up-right segment on this map)")
	# A station's stored goods show on the map.
	Cargo.add(sb.storage, r, 42, sa.cell)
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
	await shot("finances")
	await click_button("CloseFinances")
	U.check(not main.hud.finance_panel.visible, "finance graph closed")
	await key(KEY_F)
	U.check(main.hud.finance_panel.visible, "F opens the graph")
	await key(KEY_F)

	# --- one-way sign: place and flip by clicking
	var junction: Vector2i = path[2]
	await look_at_cells([junction], 1.2)
	await key(KEY_5)
	await click_cell(junction)
	U.check(main.network.signs.has(junction), "clicking a track tile placed a sign")
	var d1: int = main.network.signs[junction]
	await shot("sign_placed")
	await click_cell(junction)
	U.check(main.network.signs[junction] != d1, "clicking the sign flips its direction")
	await shot("sign_flipped")
	await key(KEY_6)
	await click_cell(junction)
	U.check(not main.network.signs.has(junction), "bulldoze removed the sign")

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
	await key(KEY_2)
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
	U.check(main.controller.tool == BuildController.Tool.SELECT, "right-click returns to Select")

	# --- year end dialog and bankruptcy
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await frames(3)
	U.check(paused and main.hud.dialog != null, "year end pauses with the report")
	await shot("year_dialog")
	var n_tiles: int = main.network.tile_count()
	await key(KEY_2)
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
