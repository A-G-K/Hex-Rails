extends SceneTree
## Edge cases. Run: godot --headless --fixed-fps 60 --path . -s tests/test_edge.gd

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
	U.check(main.place_station(off[0]) == null and main.place_train(off[0]) == null, "station/train off track refused")
	U.check(main.place_station(sa.cell) == null, "second station on the same tile refused")
	U.check(not main.place_sign(off[0]), "sign on a tile without track refused")
	main.place_track(off[0])
	U.check(not main.place_sign(off[0]), "sign on a lone track tile (nowhere to point) refused")
	m = main.economy.money
	main.place_station(Vector2i(-5, -5))
	main.place_train(Vector2i(500, 3))
	main.bulldoze(Vector2i(-1, 200))
	main.place_sign(Vector2i(-3, -3))
	U.check(main.economy.money == m, "out-of-bounds actions are harmless")
	main.bulldoze(off[0])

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
	g.update_for(BT.BULLDOZE, sa.cell, true)
	U.check(g.kind == BuildGhost.Kind.REMOVE_STATION, "bulldoze hologram picks the station first")
	main.place_sign(path[2])
	g.update_for(BT.BULLDOZE, path[2], true)
	U.check(g.kind == BuildGhost.Kind.REMOVE_SIGN and g.sign_dir == main.network.signs[path[2]], "then the sign")
	main.bulldoze(path[2])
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
	U.check(Hud.toolbar_tools() == ([BT.TRACK, BT.STATION, BT.TRAIN, BT.SIGN, BT.BULLDOZE] as Array[int]), "toolbar has every tool but Select")
	ctl.toggle_tool(BT.TRACK)
	U.check(ctl.tool == BT.TRACK and main.hud.lit_tools() == ([BT.TRACK] as Array[int]), "toggle on: Track, only Track lit")
	ctl.toggle_tool(BT.SIGN)
	U.check(ctl.tool == BT.SIGN and main.hud.lit_tools() == ([BT.SIGN] as Array[int]), "toggling another tool switches, one lit")
	ctl.toggle_tool(BT.SIGN)
	U.check(ctl.tool == BT.SELECT and main.hud.lit_tools().is_empty(), "toggling the active tool puts it away, none lit")
	for t in [BT.BULLDOZE, BT.TRAIN, BT.TRAIN, BT.STATION, BT.TRACK, BT.SELECT]:
		ctl.set_tool(t)
		U.check(main.hud.lit_tools().size() <= 1, "never more than one button lit (set_tool %d)" % t)
	ctl.set_tool(BT.SELECT)

	# --- not enough money
	main.economy.money = 5
	U.check(not main.place_track(off[1]) and not main.network.has(off[1]), "track refused when broke")
	U.check(main.place_station(path[2]) == null, "station refused when broke")
	U.check(main.place_train(sa.cell) == null, "train refused when broke")
	U.check(not main.place_sign(path[2]) and not main.network.signs.has(path[2]), "sign refused when broke")
	U.check(main.economy.money == 5, "nothing was charged while broke")
	main.economy.money = 1000000

	# --- route editing edge cases
	var t: Train = main.place_train(path[3])
	main.controller.cancel_pick()
	main.add_stop(t, sa)
	U.check(not main.add_stop(t, sa), "same station twice in a row refused")
	main.add_stop(t, sb)
	U.check(not main.add_stop(t, sa), "a stop equal to the first (would sit next to it when looping) refused")
	main.remove_stop(t, 5)
	main.remove_stop(t, -1)
	U.check(t.stops.size() == 2, "deleting a stop that doesn't exist is harmless")

	# --- bulldozing under a train is refused
	var n_tiles: int = main.network.tile_count()
	main.bulldoze(t.cell)
	U.check(main.network.tile_count() == n_tiles, "can't bulldoze track under a train")

	# --- remove the target stop mid-trip: no teleport, train re-targets
	await U.run_until(self, func(): return t.state == Train.State.MOVING and t.progress > 0.3, 600)
	var pos_before: Vector2 = t.position
	var target_before := t.stop_index
	main.remove_stop(t, target_before)
	await process_frame
	U.check(t.position.distance_to(pos_before) < 40.0 and t.stops.size() == 1, "deleting the current stop mid-trip doesn't teleport the train")
	main.add_stop(t, sa if t.stops[0]["station"] == sb else sb)

	# --- cut the line: no route, then recovers after rebuilding
	var cut: Vector2i = path[path.size() / 2]
	await U.run_until(self, func(): return t.cell != cut and t.next_cell != cut and Hex.distance(t.cell, cut) > 1, 600)
	main.bulldoze(cut)
	U.check(not main.network.has(cut), "cut the line")
	await U.run_until(self, func(): return t.state == Train.State.NO_ROUTE, 60 * 40)
	U.check(t.state == Train.State.NO_ROUTE and "No route" in t.status_text(), "train reports no route: " + t.status_text())
	main.place_track(cut)
	var reached: bool = await U.run_until(self, func(): return t.state == Train.State.LOADING, 60 * 60)
	U.check(reached, "train recovers after the track is rebuilt")

	# --- bulldoze a station on the route
	main.select_train(t)
	main.bulldoze(sb.cell)
	await process_frame
	U.check(t.stops.size() == 1 and t.stops[0]["station"] == sa, "bulldozed station is removed from the train's route")
	U.check(t.status_text() != "", "status still works: " + t.status_text())
	main.hud.refresh_info()
	main.bulldoze(sa.cell)
	await process_frame
	U.check(t.stops.is_empty() and t.state == Train.State.IDLE and "Idle" in t.status_text(), "no stations left -> idle")
	sa = main.place_station(path[0])
	sb = main.place_station(path[-1])

	# --- a route made only of stopovers doesn't lock up
	var w1: Station = main.place_station(path[2])
	var w2: Station = main.place_station(path[-3])
	main.add_stop(t, w1)
	main.add_stop(t, w2)
	for i in 2:
		while t.stops[i]["mode"] != Train.StopMode.PASS:
			main.cycle_stop_mode(t, i)
	var moved := [0.0]
	var last := [t.position]
	await U.run_until(self, func():
		moved[0] += t.position.distance_to(last[0])
		last[0] = t.position
		return false, 60 * 10)
	U.check(moved[0] > 200.0, "an all-stopover route keeps the train driving (%.0f px)" % moved[0])
	main.remove_stop(t, 0)
	main.remove_stop(t, 0)
	main.bulldoze(w1.cell)
	main.bulldoze(w2.cell)

	# --- unwanted cargo doesn't clog the train
	main.add_stop(t, sa)
	main.add_stop(t, sb)
	var unwanted := -1
	for r in GameData.resources_of_tier(1):
		if not sa.town.demand.has(r) and not sb.town.demand.has(r) and not sa.town.production.has(r):
			unwanted = r
			break
	t.cargo = [{"res": unwanted, "n": t.capacity, "origin": Vector2i(1, 1)}]
	t.stop_index = 0
	await U.run_until(self, func(): return t.state == Train.State.LOADING, 60 * 60)
	U.check(Cargo.total(t.cargo, unwanted) == 0, "cargo nobody wants is left at the station")
	var stash: Station = t.current_station()
	U.check(Cargo.total(stash.storage, unwanted) == t.capacity, "...in the station's storage (%d)" % Cargo.total(stash.storage, unwanted))

	# --- station storage cap (a depot away from towns stores drop-offs)
	var cap := Config.integer("trade.station_storage_cap")
	var dl: Array = U.straight_land(main, 3)
	for c in dl:
		main.place_track(c)
	var d0: Station = main.place_station(dl[0])
	var d1: Station = main.place_station(dl[2])
	U.check(d0.town == null and d1.town == null, "two depots away from towns")
	Cargo.add(d0.storage, unwanted, cap - 5, Vector2i(2, 2))
	var t2: Train = main.place_train(dl[1])
	main.controller.cancel_pick()
	main.add_stop(t2, d0)
	main.add_stop(t2, d1)
	main.cycle_stop_mode(t2, 0)
	main.cycle_stop_mode(t2, 1)
	main.toggle_stop_resource(t2, 0, Train.DROPOFF, unwanted)
	U.check(unwanted in t2.stop_resources(0, Train.DROPOFF), "chose to drop off the extra goods at the depot")
	t2.cargo = [{"res": unwanted, "n": 20, "origin": Vector2i(3, 3)}]
	await U.run_until(self, func(): return t2.state == Train.State.LOADING and t2.cell == d0.cell, 60 * 30)
	U.check(d0.storage_total() == cap and Cargo.total(t2.cargo, unwanted) == 15, "drop off stops at the storage cap (%d stored, %d kept)" % [d0.storage_total(), Cargo.total(t2.cargo, unwanted)])
	main.sell_train(t2)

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

	# --- selling
	main.select_train(t)
	main.controller.begin_stop_pick(t, 1)
	main.sell_train(t)
	await process_frame
	main.hud.refresh_info()
	U.check(main.selected_train == null and not main.hud.info_visible() and main.controller.pick_train == null,
		"selling the selected train closes its panel and stops stop-picking")

	# --- facing: the art follows the track (by diagonal; see Train.face), never upside down
	var ft: Train = main.place_train(path[1])
	main.controller.cancel_pick()
	main.add_stop(ft, sa)
	main.add_stop(ft, sb)
	var bad := [0]
	await U.run_until(self, func():
		if ft.state == Train.State.MOVING and ft.next_cell.x >= 0 and ft.speed > 1.0:
			var dir: Vector2 = ft._heading
			var ax := absf(dir.x)
			var ay := absf(dir.y)
			if ay < 0.3 * ax and ft._sprite.flip_h != (dir.x > 0.0):
				bad[0] += 1
			elif ay >= 0.3 * ax and ax > 0.15 * ay and ft._sprite.flip_h != ((dir.x > 0.0) == (dir.y > 0.0)):
				bad[0] += 1
			if ft._sprite.flip_v or ft._cars.any(func(c): return c.flip_v):
				bad[0] += 1  # never drawn upside down
		return false, 60 * 20)
	U.check(bad[0] == 0, "train art follows the track and is never upside down (%d bad frames)" % bad[0])

	# --- game speed: pause, 2x, 4x (Main.sim_delta)
	U.check(main.speed == 1.0 and main.hud.speed_bar.lit_speeds() == [1.0], "game starts at 1x with only 1x lit")
	U.check(not main.set_speed(3.0) and main.speed == 1.0, "a speed not on the bar is refused")
	main.set_speed(0.0)
	var town0: Town = main.world.towns[0]
	var pos0: Vector2 = ft.position
	var yt0: float = main.economy.year_time
	var town_state0 := str(town0.stock) + str(town0.demand)
	for i in 30:
		await process_frame
	U.check(ft.position == pos0 and main.economy.year_time == yt0, "pause freezes trains and the year clock")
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
	var far := [0.0]
	var p0: Vector2 = ft.position
	for i in 20:
		await process_frame
	far[0] = ft.position.distance_to(p0)
	main.set_speed(1.0)
	p0 = ft.position
	for i in 20:
		await process_frame
	U.check(far[0] > ft.position.distance_to(p0) or ft.state != Train.State.MOVING, "a train covers more ground at 4x")
	main.sell_train(ft)

	# --- a branch off a vertical run becomes a junction; trains still run
	var vr: Array = U.find_run(main, [5, 4], 7)
	if vr.size() == 7:
		for c in vr:
			main.place_track(c)
		var vs: Station = main.place_station(vr[-1])
		var vt: Train = main.place_train(vr[1])
		main.controller.cancel_pick()
		main.add_stop(vt, vs)
		if vt.stops[0]["mode"] != Train.StopMode.STOP:
			main.cycle_stop_mode(vt, 0)  # stations away from towns default to PASS
		var mid_c: Vector2i = vr[3]
		var side := -1
		for dd in [0, 3]:
			var n := Hex.neighbor(mid_c, dd)
			if main.world.is_land(n) and not main.network.has(n):
				side = dd
				break
		if side >= 0:
			main.place_track(Hex.neighbor(mid_c, side))
			U.check(main.network.connected_dirs(mid_c).size() == 3 and main.network.anchor(mid_c) == Hex.center(mid_c),
				"a branch turns a chord tile into a junction through the centre")
		var got := await U.run_until(self, func(): return vt.state == Train.State.LOADING and vt.cell == vs.cell, 60 * 30)
		U.check(got, "train still runs down the vertical line past the junction")
		main.sell_train(vt)
	main.set_speed(2.0)

	# --- year end
	main.controller.set_tool(BuildController.Tool.TRACK)
	main.controller.dragging = true
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await process_frame
	await process_frame
	U.check(paused and not main.controller.dragging and main.hud.dialog != null, "year end pauses and cancels a drag")
	var exp_before: int = main.economy.history_with_current()[-1]["expense"]
	main.continue_after_year()
	U.check(not paused and main.economy.year == 2, "continue to year 2")
	U.check(main.speed == 2.0 and main.hud.speed_bar.lit_speeds() == [2.0], "game speed survives the year-end dialog")
	main.set_speed(1.0)
	U.check(main.economy.history_with_current()[-1]["expense"] >= exp_before, "tax payment shows up as an expense in the graph data")
	main.economy.money = main.economy.tax() + main.upkeep_now()
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await process_frame
	await process_frame
	U.check(not main.economy.game_over and main.economy.money == 0, "exactly enough money survives with $0")
	main.continue_after_year()
	main.economy.money = 0
	main.economy.year_time = main.economy.year_seconds() - 0.001
	await process_frame
	await process_frame
	U.check(main.economy.game_over and paused, "can't pay -> bankrupt")
	U.finish(self)
