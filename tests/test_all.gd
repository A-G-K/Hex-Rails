extends SceneTree
## Everything together, without trains: a few years pass with stations and ocean track built; the
## test tops up the cash each year (Economy.earn) and presses Continue like a player. Invariants
## are checked every frame; screenshots at the end when SHOT is set.
## (v0.2.5: the scripted bot, its routes, trains, interchange and signs were removed.)
## Headless:   godot --headless --fixed-fps 60 --path . -s tests/test_all.gd
## With shots: SHOT=<dir> xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . --display-driver x11 --rendering-driver opengl3 -s tests/test_all.gd

const U := preload("res://tests/test_util.gd")
const YEARS := 3

var main
var shot_dir := OS.get_environment("SHOT")

var accounting_errors := 0
var years_seen := 0


func _initialize() -> void:
	main = U.start_game(self)
	await process_frame
	main.economy.money = 40000
	var start_money: int = main.economy.money
	var route: Dictionary = U.find_trade_route(main, 16, 7)
	var path: Array = route["path"]
	U.build_path(main, path)
	var sa: Station = main.place_station(path[0])
	var sb: Station = main.place_station(path[-1])
	U.check(sa != null and sb != null, "built two stations")
	_add_ocean_track()
	Engine.time_scale = 8.0
	while years_seen < YEARS:
		await process_frame
		_check_invariants(start_money)
		if paused:
			if main.hud.dialog != null:
				years_seen += 1
				main.economy.earn(20000, 0)  # stands in for a year's trade so the bill is payable
				if not _handle_year_end():
					break
			continue
	Engine.time_scale = 1.0
	U.check(not main.economy.game_over, "survived %d years" % years_seen)
	U.check(accounting_errors == 0, "money always equals start + income - spending, and the graph totals match")
	await _screenshots()
	U.finish(self)


## Close the year-end dialogs like a player pressing Continue. Returns false if bankrupt.
func _handle_year_end() -> bool:
	if main.economy.game_over:
		return false
	main.continue_after_year()
	if main.hud.new_towns_dialog:
		main.close_new_towns()
	if main.hud.resource_changes_dialog:
		main.close_resource_changes()
	if main.awaiting_year_start:
		main.set_speed(float(Config.value("speed.steps")[0]))  # every year starts paused
	return true


func _add_ocean_track() -> void:
	for c in main.network.masks.keys():
		for n in Hex.neighbors(c):
			if main.world.terrain_at(n) == GameData.Terrain.WATER and not main.network.has(n):
				U.check(main.place_track(n, c), "ocean track added next to the network")
				return


func _check_invariants(start_money: int) -> void:
	var eco: Economy = main.economy
	if not eco.game_over and eco.money != start_money + eco.totals["income"] - eco.totals["spent"]:
		accounting_errors += 1
		if accounting_errors < 3:
			print("  accounting: money %d vs expected %d" % [eco.money, start_money + eco.totals["income"] - eco.totals["spent"]])
	if Engine.get_process_frames() % 30 == 0:
		var inc := 0
		var ex := 0
		for b in eco.history_with_current():
			inc += b["income"]
			ex += b["expense"]
		if inc != eco.totals["income"] or ex != eco.totals["spent"]:
			accounting_errors += 1
			if accounting_errors < 3:
				print("  graph: income %d/%d expense %d/%d" % [inc, eco.totals["income"], ex, eco.totals["spent"]])


func _screenshots() -> void:
	if shot_dir == "":
		return
	main.hud.close_year_dialog()
	paused = false
	main.camera.position = Vector2(Hex.W * Hex.TILE_W, Hex.H * Hex.ROW_H) * 0.5
	main.camera.set_zoom_level(0.14)
	for i in 5:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(shot_dir + "/all_overview.png")
	main.toggle_finances()
	for i in 5:
		await process_frame
	var chart: FinanceChart = main.hud.finance_panel.chart
	var cr := chart.get_global_rect()
	var p := cr.position + Vector2(cr.size.x * 0.55, cr.size.y * 0.4)
	Input.warp_mouse(p)
	var ev := InputEventMouseMotion.new()
	ev.position = p
	ev.global_position = p
	Input.parse_input_event(ev)
	for i in 5:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(shot_dir + "/all_finances.png")
