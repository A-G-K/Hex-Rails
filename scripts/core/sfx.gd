class_name Sfx
extends Node
## Sound effects by name. Players run while the game is paused so dialogs can click.

const SOUNDS := {
	"cash": "confirmation_001", "build": "click_002", "error": "error_004", "place": "drop_002",
	"select": "select_001", "open": "open_001", "close": "close_001", "year": "bong_001",
}

var _players := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for key in SOUNDS:
		var p := AudioStreamPlayer.new()
		p.stream = load("res://assets/sounds/%s.ogg" % SOUNDS[key])
		add_child(p)
		_players[key] = p


func play(sound: String) -> void:
	if _players.has(sound):
		_players[sound].play()


func is_playing(sound: String) -> bool:
	return _players.has(sound) and _players[sound].playing
