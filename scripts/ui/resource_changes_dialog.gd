class_name ResourceChangesDialog
extends ModalDialog
## Shown after the new-towns dialog (or straight after the year report) when the new year
## changed what towns make or want: per town the new products, new and lost wants and the
## per-year amounts that changed (old → new). OK (`ResourceChangesOK`) calls
## Main.close_resource_changes. changes: Main.resource_changes().

var rows: Array[Control] = []  # one per town, for tests


func setup(changes: Array, m) -> void:
	name = "ResourceChangesDialog"
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", UiKit.gap(8))
	for ch in changes:
		var row := _town_row(ch)
		content.add_child(row)
		rows.append(row)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_child(content)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.custom_minimum_size.x = 520
	var max_h: float = 0.5 * UiKit.ui_size(m).y
	scroll.custom_minimum_size = Vector2(540, minf(content.get_combined_minimum_size().y + 8.0, max_h))
	open(m, "Year %d: what changed" % m.economy.year, "", [
		{"name": "ResourceChangesOK", "text": "OK", "color": Color(0.25, 0.55, 0.3), "callback": m.close_resource_changes}],
		scroll, {"width": 600.0})


func _town_row(ch: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiKit.gap(2))
	var name_l := UiKit.town_name(ch["town"], 20, UiKit.TEXT)
	name_l.name = "TownName"
	box.add_child(name_l)
	for line in ch["lines"]:
		var row := UiKit.resource_row(int(line["res"]), line["text"])
		row.get_child(2).add_theme_color_override("font_color", line["color"])
		box.add_child(row)
	return box
