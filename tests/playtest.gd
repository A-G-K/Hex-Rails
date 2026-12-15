extends SceneTree
## Balance play-test. A scripted player (tests/bot.gd) plays whole games and prints
## yearly finances. Run: godot --headless --fixed-fps 60 --path . -s tests/playtest.gd
## Env: YEARS (default 12), BOT=greedy|steady|one|idle (default greedy)

const Bot := preload("res://tests/bot.gd")
const TIME_SCALE := 10.0

var style := OS.get_environment("BOT") if OS.get_environment("BOT") != "" else "greedy"
var max_years := int(OS.get_environment("YEARS")) if OS.get_environment("YEARS") != "" else 12


func _initialize() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	main.skip_difficulty = true
	root.add_child(main)
	current_scene = main
	await process_frame
	var bot = Bot.new()
	bot.setup(main)
	if style == "idle":
		main.economy.clock_started = true  # idle never places a train, so the clock would wait forever
	Engine.time_scale = TIME_SCALE
	var think := 0.0
	var first_income := -1.0
	var rows := []
	while true:
		await process_frame
		var eco: Economy = main.economy
		if first_income < 0 and eco.totals["income"] > 0:
			first_income = eco.game_time
		if paused:
			if main.hud.dialog == null:
				continue
			var st: Dictionary = eco.year_stats
			var grown: int = main.world.towns.filter(func(t): return t.level > 1).size()
			rows.append("Y%-2d income %6d  build %6d  tax+upkeep %6s  money after %7d  routes %2d  grown towns %d" % [
				eco.year, st["income"], st["construction"], "-" if eco.game_over else str(eco.tax() + main.upkeep_now()),
				eco.money, bot.routes.size(), grown])
			if not bot.handle_year_end():
				rows.append("BANKRUPT in year %d" % eco.year)
				break
			if eco.year > max_years:
				rows.append("SURVIVED %d years" % max_years)
				break
			continue
		think -= TIME_SCALE / 60.0
		if think <= 0.0:
			think = 15.0
			if style == "greedy" or (style == "one" and bot.routes.size() < 1) or (style == "steady" and bot.routes.size() < eco.year * 2):
				bot.build_best_route()
	Engine.time_scale = 1.0
	print("BOT=%s summary:" % style)
	for r in rows:
		print("  " + r)
	var tiers := {}
	for t: Town in main.world.towns:
		for r in t.production.keys() + t.demand.keys():
			tiers[GameData.tier(r)] = tiers.get(GameData.tier(r), 0) + 1
	print("  first income after %.0fs; all-time income %s, deliveries %d; goods by tier %s" % [
		first_income, GameData.format_money(main.economy.totals["income"]), main.economy.totals["deliveries"], str(tiers)])
	quit(0)
