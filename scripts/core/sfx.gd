class_name Sfx
extends Node
## Sound effects by name. Players run while the game is paused so dialogs can click.
## A SOUNDS entry is a file name, or a dict {file, volume_db, pitch} (the last two optional). A file name
## without an extension is an .ogg in assets/sounds/; one with an extension (e.g. "x.wav") is used as is.

const SOUNDS := {
	"cash": "confirmation_001", "build": "click_002", "error": "error_004", "place": "drop_002",
	"select": "select_001", "open": "open_001", "close": "close_001", "year": "bong_001",
	"dropoff": {"file": "drop_002", "pitch": 0.8, "volume_db": 0.0},
	"pickup": {"file": "click_002", "pitch": 1.4, "volume_db": -4.0},
	"coin": {"file": "confirmation_001", "volume_db": -8.0, "pitch": 1.3},
	"tick": "tick_001", "tock": "tick_002",  # the quota warning's clock (Main._update_quota_tick)
	"clank": "impactMetal_heavy_000", "clank2": "impactMetal_heavy_001",  # train collisions (Kenney Impact Sounds)
	"levelup": "glass_001",  # a town's level bar just filled (Town.level_ready)
	"whistle": "steamwhistle_0.wav",  # a train leaves a station stop (Train, on screen only)
	"stretch": "tick_004",  # the line-tool projection grows/shrinks by a tile (play_pitched)
	"levelup_done": "confirmation_002",  # a level-up upgrade was picked (Main.choose_level_upgrade)
}
## Sounds whose volume_db comes from a config key instead of SOUNDS.
const CONFIG_VOLUME := {"tick": "quota.tick_volume_db", "tock": "quota.tick_volume_db",
	"clank": "audio.clank_volume_db", "clank2": "audio.clank_volume_db",
	"levelup": "audio.levelup_volume_db", "whistle": "audio.whistle_volume_db",
	"stretch": "audio.stretch_volume_db", "levelup_done": "audio.levelup_done_volume_db"}

var _players := {}
var _base_pitch := {}
var _base_volume := {}
var _bursts := {}  # sound -> the Tween fading its current burst (play_burst)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for key in SOUNDS:
		var p := AudioStreamPlayer.new()
		var entry = SOUNDS[key]
		var file: String = entry if entry is String else entry["file"]
		if file.get_extension() == "":
			file += ".ogg"
		p.stream = load("res://assets/sounds/%s" % file)
		if entry is Dictionary:
			p.volume_db = float(entry.get("volume_db", 0.0))
			p.pitch_scale = float(entry.get("pitch", 1.0))
		if CONFIG_VOLUME.has(key):
			p.volume_db = Config.num(CONFIG_VOLUME[key])
		add_child(p)
		_players[key] = p
		_base_pitch[key] = p.pitch_scale
		_base_volume[key] = p.volume_db


func play(sound: String) -> void:
	if _players.has(sound):
		_reset(sound)
		_players[sound].play()


## Play `sound` at pitch scale `pitch` (the stretch tick rises with the projected line's length).
func play_pitched(sound: String, pitch: float) -> void:
	if _players.has(sound):
		_reset(sound)
		_players[sound].pitch_scale = maxf(0.01, pitch)
		_players[sound].play()


## Play a short piece of `sound`: start `from` seconds into the file, fade in over `fade_in` seconds,
## hold for `seconds`, then fade out over `fade` seconds and stop (real time, also while paused).
## Both fades run in linear loudness (linear_to_db) with an ease-out curve, so there is no click.
## `pitch` > 0 overrides the pitch scale. A new call (or play) restarts cleanly at the configured volume.
func play_burst(sound: String, from: float, seconds: float, fade: float, pitch := -1.0, fade_in := 0.0) -> void:
	if not _players.has(sound):
		return
	_reset(sound)
	var p: AudioStreamPlayer = _players[sound]
	var base: float = _base_volume[sound]
	var set_gain := func(g: float) -> void: p.volume_db = base + linear_to_db(maxf(g, 0.0001))
	if pitch > 0.0:
		p.pitch_scale = pitch
	var tw := create_tween()
	if fade_in > 0.0:
		set_gain.call(0.0)
		tw.tween_method(set_gain, 0.0, 1.0, fade_in).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	p.play(maxf(0.0, from))
	tw.tween_interval(maxf(0.0, seconds))
	tw.tween_method(set_gain, 1.0, 0.0, maxf(0.01, fade)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_callback(p.stop)
	_bursts[sound] = tw


## Stop any burst fade of `sound` and restore its configured pitch and volume.
func _reset(sound: String) -> void:
	var tw: Tween = _bursts.get(sound)
	if tw != null and tw.is_valid():
		tw.kill()
	_bursts.erase(sound)
	_players[sound].pitch_scale = _base_pitch[sound]
	_players[sound].volume_db = _base_volume[sound]


func is_playing(sound: String) -> bool:
	return _players.has(sound) and _players[sound].playing
