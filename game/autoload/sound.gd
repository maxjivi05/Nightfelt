extends Node

const NAMES := ["slide", "place", "dice"]
const SINGLES := ["shuffle", "trick", "turn", "win", "lose", "click"]

var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0


func _ready() -> void:
	for n in NAMES:
		for i in 4:
			_streams["%s_%d" % [n, i]] = load("res://sounds/%s_%d.wav" % [n, i])
	for n in SINGLES:
		_streams[n] = load("res://sounds/%s.wav" % n)
	for i in 10:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


func play(sound: String, volume := 1.0) -> void:
	var level: float = Config.get_value("play", "sound") * volume
	if level <= 0.01:
		return
	var key := sound
	if sound in NAMES:
		key = "%s_%d" % [sound, randi() % 4]
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.stream = _streams[key]
	p.pitch_scale = randf_range(0.94, 1.06) if sound in NAMES else 1.0
	p.volume_db = linear_to_db(level)
	p.play()


func buzz(ms := 12) -> void:
	if Config.get_value("play", "haptics"):
		Input.vibrate_handheld(ms, 0.4)
