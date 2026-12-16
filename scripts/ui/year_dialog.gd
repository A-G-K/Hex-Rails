class_name YearDialog
extends ModalDialog
## End-of-year report shown while the game is paused: profits, expenditures,
## what's due, and next year's tax. Offers Continue (DialogButton), or a new game when bankrupt.
## Lists the towns that appeared this year (rep["new_towns"], one line each).


func setup(rep: Dictionary, lost: bool, m) -> void:
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", UiKit.gap(8))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiKit.gap(30))
	content.add_child(grid)
	var totals: Dictionary = rep["totals"]
	var rows := [
		["Profits", null, true],
		["Delivery income (%d units)" % rep["deliveries"], rep["income"], false],
		["Refunds from selling/bulldozing", rep["refunds"], false],
		["Expenditures", null, true],
		["Construction", -rep["construction"], false],
		["Annual tax", -rep["tax"], false],
		["Upkeep (%d trains on %d lines, %d stations, %d track)" % [rep["trains"], rep["lines"], rep["stations"], rep["track"]], -rep["upkeep"], false],
		["", null, false],
		["Tax + upkeep due now", -rep["due"], false],
		["Money before payment", rep["money_before"], false],
		["Money after payment", rep["money_after"], false],
		["", null, false],
		["All-time income", totals["income"], false],
		["All-time spending", -totals["spent"], false],
		["All-time profit", totals["income"] - totals["spent"], false],
	]
	for row in rows:
		var k := UiKit.label(row[0], 18 if row[2] else 16, UiKit.SECTION if row[2] else UiKit.TEXT)
		grid.add_child(k)
		var v := UiKit.label("")
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if row[1] != null:
			v.text = GameData.format_money(row[1])
			v.add_theme_color_override("font_color", Color(0.55, 1, 0.55) if row[1] >= 0 else Color(1, 0.55, 0.5))
		grid.add_child(v)
	var message := ""
	if lost:
		message = "You couldn't pay the %s bill. You survived %d year%s." % [
			GameData.format_money(rep["due"]), rep["year"] - 1, "" if rep["year"] == 2 else "s"]
	else:
		message = "Next year's tax: %s (+%s). Upkeep rises %.0f%%." % [
			GameData.format_money(GameData.tax_for_year(rep["year"] + 1)),
			GameData.format_money(GameData.tax_for_year(rep["year"] + 1) - rep["tax"]),
			(Config.num("upkeep.growth_per_year") - 1.0) * 100.0]
	var towns: Array = rep.get("new_towns", [])
	if not lost and not towns.is_empty():
		var nt := UiKit.label("New town%s: %s" % ["" if towns.size() == 1 else "s", ", ".join(PackedStringArray(towns))],
			16, TownLabel.NEW_COLOR)
		nt.name = "NewTowns"
		nt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		nt.autowrap_mode = TextServer.AUTOWRAP_WORD
		content.add_child(nt)
		# The new towns' flags with their names, centred under the text line.
		var flags := HFlowContainer.new()
		flags.name = "NewTownFlags"
		flags.alignment = FlowContainer.ALIGNMENT_CENTER
		flags.add_theme_constant_override("h_separation", UiKit.gap(14))
		for t in m.new_towns:
			flags.add_child(UiKit.town_name(t, 16, TownLabel.NEW_COLOR))
		if flags.get_child_count() > 0:
			content.add_child(flags)
		else:
			flags.free()
	var spec := {"name": "DialogButton", "text": "Start a new game", "color": UiKit.CANCEL_COLOR, "callback": m.restart} if lost else \
		{"name": "DialogButton", "text": "Continue to year %d" % (rep["year"] + 1), "color": Color(0.25, 0.55, 0.3), "callback": m.continue_after_year}
	open(m, "Bankrupt!" if lost else "Year %d survived!" % rep["year"], message, [spec], content, {
		"title_color": Color(1, 0.45, 0.4) if lost else Color(0.55, 1, 0.55),
		"subtitle": "Annual report — the game is paused"})
