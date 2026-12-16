extends SceneTree
## Edge cases. Run: godot --headless --fixed-fps 60 --path . -s tests/test_edge.gd
## (v0.2.5: the train, stop, route-editing, sign, train-list and setup-screen checks were removed
## with those features.)

const U := preload("res://tests/test_util.gd")
const T := GameData.Terrain

var main


func _initialize() -> void:
	main = U.start_game(self)
	await process_frame
	main.economy.money = 1000000
	main.economy.year_time = -1.0e6
	var route: Dictionary = U.find_trade_route(main, 16, 7)
	var path: Array = route["path"]
	U.build_path(main, path)
	var sa: Station = main.place_station(path[0])
	var sb: Station = main.place_station(path[-1])

	# --- invalid placements cost nothing
	var off: Array = U.straight_land(main, 2)
	var m: int = main.economy.money
	U.check(main.place_station(sa.cell) == null, "second station on the same tile refused")
	main.place_track(off[0])
	m = main.economy.money
	main.place_station(Vector2i(-5, -5))
	main.bulldoze(Vector2i(-1, 200))
	U.check(main.economy.money == m, "out-of-bounds actions are harmless")
	main.bulldoze(off[0])

	# --- a station on open land lays its track too, paid together
	var bare: Array = U.straight_land(main, 3)
	var bc: Vector2i = bare[1]
	var want: int = Config.integer("costs.station") + main.world.track_cost(bc)
	U.check(main.station_cost(bc) == want and main.controller.station_cost_text(bc).begins_with("Track $"),
		"station on open land costs track + station: " + main.controller.station_cost_text(bc))
	m = main.economy.money
	var auto_st: Station = main.place_station(bc)
	U.check(auto_st != null and main.network.has(bc) and main.economy.money == m - want,
		"a station on open land builds its track too and charges both (%s)" % GameData.format_money(m - main.economy.money))
	U.check(main.controller.station_cost_text(bc) == "$%d" % Config.integer("costs.station"), "on existing track the hover shows only the station cost")
	main.bulldoze(bc)
	main.bulldoze(bc)
	var blocked := Vector2i(-1, -1)
	for y in Hex.H:
		for x in Hex.W:
			var c := Vector2i(x, y)
			if blocked.x < 0 and not main.world.can_hold_track(c) and Hex.in_bounds(c) and not main.network.has(c):
				blocked = c
	m = main.economy.money
	U.check(blocked.x < 0 or (main.place_station(blocked) == null and not main.network.has(blocked) and main.economy.money == m),
		"no station (and no track) on a mountain or town tile")
	var saved: int = main.economy.money
	main.economy.money = want - 1
	U.check(main.place_station(bc) == null and not main.network.has(bc), "short of money for both: nothing is built, not even the track")
	main.economy.money = saved

	# --- build hologram: hidden where the tool can't act, shows what bulldoze removes first
	var g: BuildGhost = main.controller.ghost
	const BT := BuildController.Tool
	g.update_for(BT.TRACK, off[0], true)
	U.check(g.visible and g.kind == BuildGhost.Kind.TRACK, "track hologram on a free tile")
	g.update_for(BT.TRACK, off[0], false)
	U.check(not g.visible and g.kind == BuildGhost.Kind.NONE, "no hologram where the tool can't act")
	g.update_for(BT.TRACK, Vector2i(-2, -2), true)
	U.check(not g.visible, "no hologram off the map")
	g.update_for(BT.TRACK, path[1], true)
	U.check(not g.visible, "no track hologram over existing track")
	var nb := Vector2i(-1, -1)
	for n in Hex.neighbors(path[1]):
		if not main.network.has(n) and main.world.can_hold_track(n):
			nb = n
			break
	if nb.x >= 0:
		g.update_for(BT.TRACK, nb, true)
		U.check(g.kind == BuildGhost.Kind.TRACK and g.dirs.is_empty(), "a click's hologram shows a lone tile, not joining the track beside it")
		g.update_for(BT.TRACK, nb, true, path[1])
		U.check(g.dirs.size() == 1 and g.dirs[0] == Hex.dir_between(nb, path[1]), "a drag's hologram links only to the tile it came from")
	g.update_for(BT.BULLDOZE, sa.cell, true)
	U.check(g.kind == BuildGhost.Kind.REMOVE_STATION, "bulldoze hologram picks the station first")
	g.update_for(BT.BULLDOZE, path[2], true)
	U.check(g.kind == BuildGhost.Kind.REMOVE_TRACK and g.dirs == main.network.connected_dirs(path[2]), "then the track")
	g.update_for(BT.SELECT, path[2], true)
	U.check(not g.visible, "Select shows no hologram")

	# --- screen bob: every build pulses, capped, and it settles
	for i in ScreenBob.MAX_PULSES + 3:
		main.screen_bob.pulse(Hex.center(path[0]))
	U.check(main.screen_bob.active_pulses() == ScreenBob.MAX_PULSES, "screen bob keeps at most %d pulses" % ScreenBob.MAX_PULSES)
	await U.run_until(self, func(): return not main.screen_bob.is_active(), 120)
	U.check(not main.screen_bob.is_active(), "screen bob settles and hides")
	var n0: int = main.network.tile_count()
	main.place_track(off[1])
	U.check(main.network.tile_count() == n0 + 1 and main.screen_bob.active_pulses() == 1, "placing track starts one screen bob")
	main.bulldoze(off[1])
	U.check(main.screen_bob.active_pulses() == 2, "bulldozing bobs too")
	U.check(main.screen_bob.pulse_directions() == ([ScreenBob.BUILD, ScreenBob.REMOVE] as Array[float]),
		"building bobs down, bulldozing bobs the opposite way: %s" % [main.screen_bob.pulse_directions()])

	# --- tools toggle: one at a time, the active tool's button/key puts it away
	var ctl: BuildController = main.controller
	ctl.toggle_tool(BT.TRACK)
	U.check(ctl.tool == BT.TRACK and main.hud.lit_tools() == ([BT.TRACK] as Array[int]), "toggle on: Track, only Track lit")
	ctl.toggle_tool(BT.STATION)
	U.check(ctl.tool == BT.STATION and main.hud.lit_tools() == ([BT.STATION] as Array[int]), "toggling another tool switches, one lit")
	ctl.toggle_tool(BT.STATION)
	U.check(ctl.tool == BT.SELECT and main.hud.lit_tools().is_empty(), "toggling the active tool puts it away, none lit")
	for t in [BT.BULLDOZE, BT.STATION, BT.STATION, BT.TRACK, BT.SELECT]:
		ctl.set_tool(t)
		U.check(main.hud.lit_tools().size() <= 1, "never more than one button lit (set_tool %d)" % t)
	ctl.set_tool(BT.SELECT)

	# --- drag brush: shrinks with mouse speed, takes a cell only near its centre
	var half := Hex.TILE_W * 0.5
	ctl.mouse_speed = 0.0
	var r_slow: float = ctl.brush_radius()
	ctl.mouse_speed = Config.num("input.brush_speed_ref") * 2.0
	var r_fast: float = ctl.brush_radius()
	U.check(is_equal_approx(r_slow, Config.num("input.brush_slow") * half) and is_equal_approx(r_fast, Config.num("input.brush_fast") * half),
		"brush radius %.1f still, %.1f fast" % [r_slow, r_fast])
	U.check(r_slow > r_fast, "the brush shrinks as the mouse moves faster")
	ctl.mouse_speed = Config.num("input.brush_speed_ref") * 0.5
	U.check(ctl.brush_radius() < r_slow and ctl.brush_radius() > r_fast, "half speed gives a brush in between")
	ctl.mouse_speed = 0.0
	var brc := Vector2i(Hex.W / 2, Hex.H / 2)
	var brn := Hex.neighbor(brc, 0)  # east: centres 120 px apart, edge midway
	var bmid := (Hex.center(brc) + Hex.center(brn)) * 0.5
	U.check(BuildController.drag_target(Hex.center(brc) + Vector2(5, 3), r_fast) == brc, "a point near a centre is taken even by the fast brush")
	U.check(BuildController.drag_target(bmid + Vector2(-8, 0), r_fast) == BuildController.NO_CELL, "fast brush takes nothing in the band between centres")
	U.check(BuildController.drag_target(bmid + Vector2(-8, 0), r_slow) == brc, "slow brush takes the nearest centre")
	U.check(BuildController.drag_target(bmid + Vector2(8, 0), r_slow) == brn, "slow brush takes the other side's centre past the edge")
	U.check(BuildController.drag_target(Hex.center(brc) + Vector2(0, -50), r_slow) == brc, "nearest centre wins near a cell's top")

	# --- not enough money
	main.economy.money = 5
	U.check(not main.place_track(off[1]) and not main.network.has(off[1]), "track refused when broke")
	U.check(main.place_station(path[2]) == null, "station refused when broke")
	U.check(main.economy.money == 5, "nothing was charged while broke")
	main.economy.money = 1000000

	# --- towns never grow onto track or stations
	var town: Town = sa.town
	var free_before := []
	for tc in town.tiles:
		for n in Hex.neighbors(tc):
			if main.world.is_land(n) and not main.world.town_at.has(n) and n not in free_before:
				free_before.append(n)
	var left_free: Vector2i = free_before[-1]
	for c in free_before.slice(0, free_before.size() - 1):
		main.place_track(c)
	var tiles_before := town.tiles.size()
	var r0: int = town.demand.keys()[0]
	var step := town.next_growth()
	U.check(not step.is_empty(), "town can still grow")
	town.demand[r0] = 9999.0
	town.accept(r0, int(step["deliveries_needed"]))
	var on_track := town.tiles.filter(func(c): return main.network.has(c) or main.stations.has(c))
	U.check(on_track.is_empty() and town.tiles.size() == tiles_before + 1 and left_free in town.tiles,
		"growing town builds only on the one free tile, never on track (%d -> %d tiles)" % [tiles_before, town.tiles.size()])

	# --- game speed: pause, 2x, 4x (Main.sim_delta)
	U.check(main.speed == 1.0 and main.hud.speed_bar.lit_speeds() == [1.0], "game starts at 1x with only 1x lit")
	U.check(not main.set_speed(3.0) and main.speed == 1.0, "a speed not on the bar is refused")
	main.set_speed(0.0)
	var town0: Town = main.world.towns[0]
	var yt0: float = main.economy.year_time
	var town_state0 := str(town0.stock) + str(town0.demand)
	for i in 30:
		await process_frame
	U.check(main.economy.year_time == yt0, "pause freezes the year clock")
	U.check(str(town0.stock) + str(town0.demand) == town_state0, "pause freezes towns (stock and demand)")
	U.check(main.hud.speed_bar.lit_speeds() == [0.0] and main.hud.speed_bar.status_text() == "Paused", "pause lit alone, Paused shown")
	main.toggle_pause()
	U.check(main.speed == 1.0, "unpausing returns to the speed before")
	var clock := func(s: float) -> float:
		main.set_speed(s)
		var y0: float = main.economy.year_time
		for i in 20:
			await process_frame
		return main.economy.year_time - y0
	var c1: float = await clock.call(1.0)
	var c2: float = await clock.call(2.0)
	var c4: float = await clock.call(4.0)
	U.check(absf(c2 - 2.0 * c1) < 0.01 and absf(c4 - 4.0 * c1) < 0.01, "2x and 4x run the clock 2 and 4 times as fast (%.3f %.3f %.3f)" % [c1, c2, c4])
	main.set_speed(4.0)
	main.toggle_pause()
	main.toggle_pause()
	U.check(main.speed == 4.0 and main.hud.speed_bar.lit_speeds() == [4.0], "pause/unpause keeps 4x")
	# Tab: cycle_speed walks speed.steps and wraps; from pause it resumes one step on.
	main.set_speed(1.0)
	var seen: Array = []
	for i in 3:
		main.cycle_speed()
		seen.append(main.speed)
	U.check(seen == [2.0, 4.0, 1.0] and main.hud.speed_bar.lit_speeds() == [1.0], "cycle_speed 1 -> 2 -> 4 -> 1: %s" % [seen])
	main.set_speed(2.0)
	main.toggle_pause()
	main.cycle_speed()
	U.check(main.speed == 4.0 and main.hud.speed_bar.lit_speeds() == [4.0], "cycle_speed while paused resumes at the step after 2x")

	# --- a branch off a vertical run becomes a junction
	var vr: Array = U.find_run(main, [5, 4], 7)
	if vr.size() == 7:
		U.build_path(main, vr)
		var mid_c: Vector2i = vr[3]
		var side := -1
		for dd in [0, 3]:
			var n := Hex.neighbor(mid_c, dd)
			if main.world.is_land(n) and not main.network.has(n):
				side = dd
				break
		if side >= 0:
			main.place_track(Hex.neighbor(mid_c, side), mid_c)
			U.check(main.network.connected_dirs(mid_c).size() == 3 and main.network.anchor(mid_c) == Hex.center(mid_c),
				"a branch turns a chord tile into a junction through the centre")
	main.set_speed(2.0)

	# --- year end (with room for new towns: the test map starts full)
	var cap0: int = Config.data["map"]["town_count"]
	Config.data["map"]["town_count"] = main.world.towns.size() + 5
	var towns0: int = main.world.towns.size()
	main.controller.set_tool(BuildController.Tool.TRACK)
	main.controller.dragging = true
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await process_frame
	await process_frame
	U.check(paused and not main.controller.dragging and main.hud.dialog != null, "year end pauses and cancels a drag")
	var added: Array = main.new_towns.duplicate()
	U.check(main.world.towns.size() == towns0 + added.size(), "a paid year end adds the new towns to the map (%d)" % added.size())
	var nt_label: Label = main.hud.dialog.find_child("NewTowns", true, false)
	U.check(nt_label != null and added.all(func(t): return nt_label.text.contains(t.name)), "the year report lists the new towns: %s" % (nt_label.text if nt_label else "none"))
	U.check(added.all(func(t): return main.label_for(t) != null and main.label_for(t).is_new), "new towns' labels are tagged NEW")
	U.check(added.all(func(t): return main.stations.keys().all(func(s): return Hex.distance(s, t.center) >= Config.integer("towns.station_clearance"))),
		"new towns keep clear of stations")
	var exp_before: int = main.economy.history_with_current()[-1]["expense"]
	main.continue_after_year()
	var ntd: NewTownsDialog = main.hud.new_towns_dialog
	U.check(paused and main.economy.year == 2 and main.hud.dialog == null and ntd != null,
		"after Continue the new-towns dialog opens and the game stays paused")
	U.check(ntd != null and ntd.rows.size() == added.size() and ntd.find_child("NewTownsOK", true, false) != null,
		"the new-towns dialog has one row per town and an OK button")
	var head: Label = ntd.find_child("NewTownsHeading", true, false) if ntd else null
	U.check(head != null and head.text == main.new_towns_message(added), "the dialog heading: %s" % (head.text if head else "none"))
	U.check(main.hud.toast_text() == "", "no new-towns toast any more: '%s'" % main.hud.toast_text())
	await process_frame
	await process_frame
	U.check(paused and main.economy.year_time < 0.1, "the clock stays stopped while the dialog shows")
	main.close_new_towns()
	U.check(not paused and main.hud.new_towns_dialog == null, "OK closes the dialog and resumes the game")
	U.check(main.new_towns.is_empty(), "the new towns are shown once")
	main.close_new_towns()
	U.check(not paused, "a second close does nothing")
	U.check(main.speed == 0.0 or main.speed == 2.0, "game speed after the year-end dialog is the paused year start or the old speed")
	main.set_speed(1.0)
	U.check(main.economy.history_with_current()[-1]["expense"] >= exp_before, "tax payment shows up as an expense in the graph data")
	main.economy.money = main.economy.tax() + main.upkeep_now()
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await process_frame
	await process_frame
	U.check(not main.economy.game_over and main.economy.money == 0, "exactly enough money survives with $0")
	U.check(added.all(func(t): return not main.label_for(t).is_new), "last year's NEW tags clear at the next year end")
	main.continue_after_year()
	U.check(paused and main.hud.new_towns_dialog != null, "the dialog shows again for this year's towns")
	main.close_new_towns()
	var towns_before_loss: int = main.world.towns.size()
	main.economy.money = 0
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await process_frame
	await process_frame
	U.check(main.economy.game_over and paused, "can't pay -> bankrupt")
	U.check(main.world.towns.size() == towns_before_loss and main.new_towns.is_empty()
		and main.hud.dialog.find_child("NewTowns", true, false) == null, "no new towns when bankrupt")
	U.check(main.hud.new_towns_dialog == null, "no new-towns dialog when bankrupt")
	Config.data["map"]["town_count"] = cap0
	U.check(main.new_towns_message([]) == "", "no notice text without new towns")
	await _lost_game_checks()
	U.finish(self)


## Bug: the new-towns dialog appeared after losing. Follows the player's path (bill unpaid ->
## the Bankrupt report -> its button) and checks no route from a lost year reaches the dialog.
## Runs last: starting over reloads the scene.
func _lost_game_checks() -> void:
	U.check(main.economy.game_over and main.hud.dialog != null, "lost-game checks start on the Bankrupt report")
	var btn: Button = main.hud.dialog.find_child("DialogButton", true, false) if main.hud.dialog else null
	U.check(btn != null and btn.text == "Start a new game", "the Bankrupt report offers only a new game: %s" % (btn.text if btn else "none"))
	# A dialog left open from earlier must not survive a lost year end, nor resume the lost game.
	main.hud.show_new_towns([main.world.towns[0]])
	main.close_new_towns()
	U.check(paused and main.hud.new_towns_dialog == null and main.new_towns.is_empty(),
		"closing a new-towns dialog after a loss doesn't resume the lost game")
	main.hud.show_new_towns([main.world.towns[0]])
	main.economy.year_time = main.economy.year_seconds() + 1.0
	main._end_year()
	U.check(main.hud.new_towns_dialog == null and main.new_towns.is_empty(), "a lost year end closes any new-towns dialog")
	var old = main
	btn = main.hud.dialog.find_child("DialogButton", true, false)
	btn.pressed.emit()  # the player's click on "Start a new game"
	U.check(old.restarting and old.new_towns.is_empty() and old.hud.new_towns_dialog == null and old.hud.dialog == null,
		"starting over clears the new towns and closes both dialogs")
	old._process(0.1)  # the old scene still lives until the end of the frame, now unpaused
	U.check(old.hud.dialog == null and old.hud.new_towns_dialog == null and old.sim_delta(1.0) == 0.0,
		"the old scene doesn't run another year end before it is freed")
	await process_frame
	await process_frame
	main = current_scene
	U.check(main != old and main.economy.year == 1 and not main.economy.game_over, "Start a new game reloads a fresh game")
	U.check(main.hud.new_towns_dialog == null and main.hud.dialog == null and main.new_towns.is_empty() and not paused,
		"no new-towns dialog or year report after starting over")
	await process_frame
	U.check(main.hud.new_towns_dialog == null, "still no new-towns dialog a frame later")
