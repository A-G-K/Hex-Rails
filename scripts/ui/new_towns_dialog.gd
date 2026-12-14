class_name NewTownsDialog
extends ModalDialog
## Shown after Continue on the year-end report when towns appeared, while the game stays
## paused: the "Due to your success" heading, then one row per new town with its name,
## where it is (Main.town_description) and what it makes and wants. OK (`NewTownsOK`)
## calls Main.close_new_towns, which resumes play.

var rows: Array[Control] = []  # one per town, for tests


func setup(towns: Array, m) -> void:
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", UiKit.gap(8))
	var head := UiKit.label(m.new_towns_message(towns), 16, Color(0.7, 0.75, 0.85))
	head.name = "NewTownsHeading"
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	head.autowrap_mode = TextServer.AUTOWRAP_WORD
	head.custom_minimum_size.x = 520
	content.add_child(head)
	content.add_child(HSeparator.new())
	for t in towns:
		var row := _town_row(t, m)
		content.add_child(row)
		rows.append(row)
	open(m, "New town%s!" % ("" if towns.size() == 1 else "s"), "", [
		{"name": "NewTownsOK", "text": "OK", "color": Color(0.25, 0.55, 0.3), "callback": m.close_new_towns}],
		content, {"title_color": TownLabel.NEW_COLOR})


func _town_row(t: Town, main) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiKit.gap(2))
	var name_l := UiKit.town_name(t, 20, TownLabel.NEW_COLOR)  # flag + name (child "Name")
	name_l.name = "TownName"
	box.add_child(name_l)
	var where: String = main.town_description(t)
	if where.begins_with(t.name + ": "):
		where = where.substr(t.name.length() + 2)
	box.add_child(UiKit.label(where, 16, UiKit.TEXT))
	var goods := HBoxContainer.new()
	goods.add_theme_constant_override("separation", UiKit.gap(4))
	_add_goods(goods, "Makes", t.production.keys(), UiKit.PICKUP_COLOR)
	_add_goods(goods, "Wants", t.demand.keys(), UiKit.DROPOFF_COLOR)
	box.add_child(goods)
	return box


func _add_goods(into: HBoxContainer, what: String, res: Array, col: Color) -> void:
	if res.is_empty():
		return
	if into.get_child_count() > 0:
		into.add_child(UiKit.label("   ", 16))
	into.add_child(UiKit.label(what + ":", 16, col))
	for r in res:
		var icon := GameData.make_icon(int(r), 26)
		icon.tooltip_text = UiKit.tip(GameData.res_name(int(r)))
		icon.mouse_filter = Control.MOUSE_FILTER_PASS
		into.add_child(icon)
