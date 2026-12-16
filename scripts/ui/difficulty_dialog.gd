class_name DifficultyDialog
extends ModalDialog
## Shown when a game starts (and again after Restart): one big button per preset in
## data/difficulty.json (Difficulty_casual / Difficulty_normal / Difficulty_challenging), with no
## other text. Picking one calls Main.set_difficulty, which applies it and
## closes the dialog.

const COLORS := {"casual": Color(0.25, 0.55, 0.3), "normal": Color(0.25, 0.45, 0.7), "challenging": Color(0.7, 0.3, 0.25)}


func setup(m) -> void:
	name = "DifficultyDialog"
	var presets: Dictionary = Config.difficulty_data().get("presets", {})
	var specs := []
	for key in presets:
		specs.append({"name": "Difficulty_%s" % key, "text": presets[key].get("label", key),
			"color": COLORS.get(key, UiKit.CARGO_COLOR), "callback": m.set_difficulty.bind(key)})
	open(m, "Difficulty", "", specs, null, {"width": 600.0})
