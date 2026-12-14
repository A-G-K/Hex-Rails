class_name YearDialog
extends Control
## End-of-year report shown while the game is paused: profits, expenditures,
## what's due, and next year's tax. Offers Continue, or a new game when bankrupt.
## Lists the towns that appeared this year (rep["new_towns"], one line each).


func setup(rep: Dictionary, lost: bool, main) -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var p := UiKit.panel(0.95)
	p.custom_minimum_size.x = 560
	center.add_child(p)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(8))
	p.add_child(vb)
	var title := UiKit.label("Bankrupt!" if lost else "Year %d survived!" % rep["year"], 32,
		Color(1, 0.45, 0.4) if lost else Color(0.55, 1, 0.55))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var sub := UiKit.label("Annual report — the game is paused", 16, Color(0.7, 0.75, 0.85))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(sub)
	vb.add_child(HSeparator.new())
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiKit.gap(30))
	vb.add_child(grid)
	var totals: Dictionary = rep["totals"]
	var rows := [
		["Profits", null, true],
		["Delivery income (%d units)" % rep["deliveries"], rep["income"], false],
		["Refunds from selling/bulldozing", rep["refunds"], false],
		["Expenditures", null, true],
		["Construction", -rep["construction"], false],
		["Annual tax", -rep["tax"], false],
		["Upkeep (%d trains, %d stations, %d track, %d signs)" % [rep["trains"], rep["stations"], rep["track"], rep["signs"]], -rep["upkeep"], false],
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
	vb.add_child(HSeparator.new())
	var msg := UiKit.label("")
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	if lost:
		msg.text = "You couldn't pay the %s bill. You survived %d year%s." % [
			GameData.format_money(rep["due"]), rep["year"] - 1, "" if rep["year"] == 2 else "s"]
	else:
		msg.text = "Next year's tax: %s (+%s). Upkeep rises %.0f%%." % [
			GameData.format_money(GameData.tax_for_year(rep["year"] + 1)),
			GameData.format_money(GameData.tax_for_year(rep["year"] + 1) - rep["tax"]),
			(Config.num("upkeep.growth_per_year") - 1.0) * 100.0]
	vb.add_child(msg)
	var towns: Array = rep.get("new_towns", [])
	if not lost and not towns.is_empty():
		var nt := UiKit.label("New town%s: %s" % ["" if towns.size() == 1 else "s", ", ".join(PackedStringArray(towns))],
			16, TownLabel.NEW_COLOR)
		nt.name = "NewTowns"
		nt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		nt.autowrap_mode = TextServer.AUTOWRAP_WORD
		vb.add_child(nt)
		# The new towns' flags with their names, centred under the text line.
		var flags := HFlowContainer.new()
		flags.name = "NewTownFlags"
		flags.alignment = FlowContainer.ALIGNMENT_CENTER
		flags.add_theme_constant_override("h_separation", UiKit.gap(14))
		for t in main.new_towns:
			flags.add_child(UiKit.town_name(t, 16, TownLabel.NEW_COLOR))
		if flags.get_child_count() > 0:
			vb.add_child(flags)
		else:
			flags.free()
	var btn := Button.new()
	btn.name = "DialogButton"
	btn.custom_minimum_size = Vector2(0, 48)
	btn.add_theme_font_size_override("font_size", UiKit.size(20))
	btn.focus_mode = Control.FOCUS_NONE
	if lost:
		btn.text = "Start a new game"
		btn.pressed.connect(main.restart)
	else:
		btn.text = "Continue to year %d" % (rep["year"] + 1)
		btn.pressed.connect(main.continue_after_year)
	vb.add_child(btn)
