class_name WinDialog
extends ModalDialog
## Shown when the goal year (config goal.win_year) ends and the tax can be paid, before that
## year's report, while the game is paused. WinRestart starts a new game (Main.restart); WinContinue keeps playing with no
## end (Main.continue_endless).


func setup(year: int, m) -> void:
	name = "WinDialog"
	var totals: Dictionary = m.economy.totals
	var msg := "You reached year %d! You earned %s in total and delivered %d units." % [
		year, GameData.format_money(totals["income"]), totals["deliveries"]]
	open(m, "★ You win! ★", msg, [
		{"name": "WinRestart", "text": "New game", "color": UiKit.CARGO_COLOR, "callback": m.restart},
		{"name": "WinContinue", "text": "Keep playing (endless mode)", "color": UiKit.ADD_COLOR, "callback": m.continue_endless,
			"tooltip": "Carry on with no end: the tax keeps rising."}],
		null, {"title_color": Color(1, 0.85, 0.25), "title_size": 34})
