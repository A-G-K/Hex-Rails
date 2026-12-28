class_name QuotaFailedDialog
extends ModalDialog
## Shown at year end, instead of the year report, when a must-have quota town wasn't satisfied:
## the game is lost. One row per failed town with how many of its quota were met. The only
## button (`QuotaRestart`) starts a new game (Main.restart). towns: Main.quotas.unmet_towns().

## Title colour (red), shared with the quota rows.
const TITLE_COLOR := Color(1.0, 0.45, 0.4)

var rows: Array[Control] = []  # one per town, for tests


func setup(towns: Array, m) -> void:
	name = "QuotaFailedDialog"
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", UiKit.gap(8))
	for t in towns:
		var need: int = m.quotas.need(t)
		var row := quota_row(t, need, " (%d/%d met)" % [m.quotas.met(t), need])
		content.add_child(row)
		rows.append(row)
	var msg := "%s didn't get %s must-have goods. You survived %d year%s." % [
		_names(towns), "its" if towns.size() == 1 else "their", m.economy.year - 1, "" if m.economy.year == 2 else "s"]
	open(m, "Quota missed!", msg, [
		{"name": "QuotaRestart", "text": "Start a new game", "color": UiKit.CANCEL_COLOR, "callback": m.restart}],
		content, {"title_color": TITLE_COLOR, "subtitle": "Year %d ended — the game is over" % m.economy.year})


static func _names(towns: Array) -> String:
	var n := PackedStringArray()
	for t in towns:
		n.append(t.name)
	return ", ".join(n)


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
		icon.tooltip_text = UiKit.tip(UiKit.res_tooltip(int(r), GameData.res_name(int(r)) + (" (satisfied)" if done else "")))
		icon.mouse_filter = Control.MOUSE_FILTER_PASS
		if done:
			icon.self_modulate = Color(0.6, 1.0, 0.6)  # replaces the tint (make_icon tints self_modulate)
		goods.add_child(icon)
	if goods.get_child_count() > 0:
		box.add_child(goods)
	else:
		goods.free()
	return box
