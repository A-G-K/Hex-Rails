class_name QuotaFailedDialog
extends ModalDialog
## Shown at year end, instead of the year report, when a must-have quota town wasn't satisfied:
## the game is lost. One row per failed town with how many of its quota were met. The only
## button (`QuotaRestart`) starts a new game (Main.restart). towns: Main.quotas.unmet_towns().

var rows: Array[Control] = []  # one per town, for tests


func setup(towns: Array, m) -> void:
	name = "QuotaFailedDialog"
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", UiKit.gap(8))
	for t in towns:
		var need: int = m.quotas.need(t)
		var row := QuotaDialog.quota_row(t, need, " (%d/%d met)" % [m.quotas.met(t), need])
		content.add_child(row)
		rows.append(row)
	var msg := "%s didn't get %s must-have goods. You survived %d year%s." % [
		_names(towns), "its" if towns.size() == 1 else "their", m.economy.year - 1, "" if m.economy.year == 2 else "s"]
	open(m, "Quota missed!", msg, [
		{"name": "QuotaRestart", "text": "Start a new game", "color": UiKit.CANCEL_COLOR, "callback": m.restart}],
		content, {"title_color": QuotaDialog.TITLE_COLOR, "subtitle": "Year %d ended — the game is over" % m.economy.year})


static func _names(towns: Array) -> String:
	var n := PackedStringArray()
	for t in towns:
		n.append(t.name)
	return ", ".join(n)
