class_name Sfx
extends Node
## Sound effects by name. Players run while the game is paused so dialogs can click.
## A SOUNDS entry is a file name, or a dict {file, volume_db, pitch} (the last two optional).

const SOUNDS := {
	"cash": "confirmation_001", "build": "click_002", "error": "error_004", "place": "drop_002",
	"select": "select_001", "open": "open_001", "close": "close_001", "year": "bong_001",
	"dropoff": {"file": "drop_002", "pitch": 0.8, "volume_db": 0.0},
	"pickup": {"file": "click_002", "pitch": 1.4, "volume_db": -4.0},
	"coin": {"file": "confirmation_001", "volume_db": -8.0, "pitch": 1.3},
	"tick": "tick_001", "tock": "tick_002",  # the quota warning's clock (Main._update_quota_tick)
	"clank": "impactMetal_heavy_000", "clank2": "impactMetal_heavy_001",  # train collisions (Kenney Impact Sounds)
	"levelup": {"file": "bong_001", "pitch": 1.6},  # a town's level bar just filled (Town.level_ready)
}
## Sounds whose volume_db comes from a config key instead of SOUNDS.
const CONFIG_VOLUME := {"tick": "quota.tick_volume_db", "tock": "quota.tick_volume_db",
	"clank": "audio.clank_volume_db", "clank2": "audio.clank_volume_db",
	"levelup": "audio.levelup_volume_db"}

var _players := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for key in SOUNDS:
		var p := AudioStreamPlayer.new()
		var entry = SOUNDS[key]
		var file: String = entry if entry is String else entry["file"]
		p.stream = load("res://assets/sounds/%s.ogg" % file)
		if entry is Dictionary:
			p.volume_db = float(entry.get("volume_db", 0.0))
			p.pitch_scale = float(entry.get("pitch", 1.0))
		if CONFIG_VOLUME.has(key):
			p.volume_db = Config.num(CONFIG_VOLUME[key])
		add_child(p)
		_players[key] = p


func play(sound: String) -> void:
	if _players.has(sound):
		_players[sound].play()


func is_playing(sound: String) -> bool:
	return _players.has(sound) and _players[sound].playing
