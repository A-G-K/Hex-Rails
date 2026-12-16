class_name ResourceChangesDialog
extends ModalDialog
## Shown after the new-towns dialog (or straight after the year report) when the year end
## changed what towns make or want. Compact, no scroll: at most 3 towns (biggest change
## first), each a row with the town's flag and name, a "Level N" tag when it levelled up, and
## up to 2 short goods lines (e.g. "Makes Planks 60/yr", "Wants Grain 80 → 120/yr").
## OK (`ResourceChangesOK`) calls Main.close_resource_changes.
## changes: Main.resource_changes(), entries {town, level (0 = no level-up), lines: [{res, color, text}]}.

const MAX_TOWNS := 3
const MAX_LINES := 2
const LEVEL_COLOR := Color(1.0, 0.85, 0.25)

var rows: Array[Control] = []  # one per town, for tests


func setup(changes: Array, m) -> void:
	name = "ResourceChangesDialog"
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", UiKit.gap(6))
	for ch in changes.slice(0, MAX_TOWNS):
		var row := _town_row(ch)
		content.add_child(row)
		rows.append(row)
	open(m, "Year %d: what changed" % m.economy.year, "", [
		{"name": "ResourceChangesOK", "text": "OK", "color": Color(0.25, 0.55, 0.3), "callback": m.close_resource_changes}],
		content, {"width": 520.0, "title_size": 26})


func _town_row(ch: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiKit.gap(2))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiKit.gap(8))
	var name_l := UiKit.town_name(ch["town"], 18, UiKit.TEXT)
	name_l.name = "TownName"
	head.add_child(name_l)
	var level := int(ch.get("level", 0))
	if level > 0:
		var tag := UiKit.label("Level %d" % level, 16, LEVEL_COLOR)
		tag.name = "LevelTag"
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(tag)
	box.add_child(head)
	for line in (ch.get("lines", []) as Array).slice(0, MAX_LINES):
		var row := UiKit.resource_row(int(line["res"]), line["text"])
		row.get_child(2).add_theme_color_override("font_color", line["color"])
		box.add_child(row)
	return box
