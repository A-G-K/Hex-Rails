class_name QuotaDialog
extends ModalDialog
## Shown at the start of a year that has must-have quotas (after the changes dialog, while the
## new year waits paused): one row per quota town, "<Town>: satisfy N of its M wants" with the
## icons of what it wants, and the note that missing one loses the game. OK (`QuotaOK`) calls
## Main.close_quota_dialog. entries: Main.quotas.active ({town, need}).

const TITLE_COLOR := Color(1.0, 0.45, 0.4)
const NOTE := "Fill these before the year ends or you lose."

var rows: Array[Control] = []  # one per town, for tests


func setup(entries: Array, m) -> void:
	name = "QuotaDialog"
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", UiKit.gap(8))
	for e in entries:
		var row := quota_row(e["town"], int(e["need"]))
		content.add_child(row)
		rows.append(row)
	open(m, "Must-have quotas", NOTE, [
		{"name": "QuotaOK", "text": "OK", "color": Color(0.25, 0.55, 0.3), "callback": m.close_quota_dialog}],
		content, {"title_color": TITLE_COLOR, "subtitle": "Year %d" % m.economy.year, "message_color": TITLE_COLOR})


## "<flag> Town: satisfy N of its M wants" and the wanted goods' icons; `extra` is appended
## (e.g. " (1/2 met)").
static func quota_row(t: Town, need: int, extra := "") -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiKit.gap(2))
	var wants: Array = t.demand.keys()
	var head := UiKit.town_name(t, 20, UiKit.TEXT, "%s: satisfy %d of its %d want%s%s" % [
		t.name, need, wants.size(), "" if wants.size() == 1 else "s", extra])
	head.name = "TownName"
	box.add_child(head)
	var goods := HBoxContainer.new()
	goods.add_theme_constant_override("separation", UiKit.gap(4))
	for r in wants:
		var done: bool = t.call("want_satisfied", int(r))  # Town.want_satisfied (world layer)
		var icon := GameData.make_icon(int(r), 26)
		icon.tooltip_text = UiKit.tip(GameData.res_name(int(r)) + (" (satisfied)" if done else ""))
		icon.mouse_filter = Control.MOUSE_FILTER_PASS
		if done:
			icon.modulate = Color(0.6, 1.0, 0.6)
		goods.add_child(icon)
	if goods.get_child_count() > 0:
		box.add_child(goods)
	else:
		goods.free()
	return box
