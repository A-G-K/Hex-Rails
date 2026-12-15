class_name Settings
## The player's own settings (UI size and master volume), kept in user://settings.cfg so they
## survive restarts. ui_size is relative to config ui.scale (1.0 = 100% = that scale; see
## UiKit.ui_scale); the volume default is audio.default_volume.

const PATH := "user://settings.cfg"
const SECTION := "settings"

static var ui_size := 1.0
static var volume := 1.0
static var _loaded := false


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	ui_size = 1.0
	volume = Config.num("audio.default_volume")
	var f := ConfigFile.new()
	if f.load(PATH) == OK:
		ui_size = float(f.get_value(SECTION, "ui_size", ui_size))  # an old absolute "ui_scale" key is ignored
		volume = float(f.get_value(SECTION, "volume", volume))
	ui_size = clampf(ui_size, Config.num("ui.size_min"), Config.num("ui.size_max"))
	volume = clampf(volume, 0.0, 1.0)
	apply_volume()


## Set the relative UI size (snapped to ui.size_step, held to ui.size_min..max) and save it.
static func set_ui_size(v: float) -> void:
	ensure_loaded()
	ui_size = clampf(snappedf(v, Config.num("ui.size_step")), Config.num("ui.size_min"), Config.num("ui.size_max"))
	save()


## Set the master volume (0..1), apply it and save it.
static func set_volume(v: float) -> void:
	ensure_loaded()
	volume = clampf(v, 0.0, 1.0)
	apply_volume()
	save()


## The master bus follows `volume` (muted at 0).
static func apply_volume() -> void:
	AudioServer.set_bus_mute(0, volume <= 0.001)
	if volume > 0.001:
		AudioServer.set_bus_volume_db(0, linear_to_db(volume))


static func save() -> void:
	var f := ConfigFile.new()
	f.set_value(SECTION, "ui_size", ui_size)
	f.set_value(SECTION, "volume", volume)
	f.save(PATH)
