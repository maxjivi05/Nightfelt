extends Node

signal ready_to_play

const EVENTS := {
	"deal": ["Effects", 1, 1.05],
	"slide": ["Effects", 1, 1.05],
	"place": ["Effects", 2, 1.05],
	"lift": ["Effects", 0, 1.05],
	"fan": ["Effects", 1, 1.04],
	"riffle": ["Effects", 2, 1.02],
	"bridge": ["Effects", 2, 1.02],
	"square": ["Effects", 2, 1.03],
	"gather": ["Effects", 1, 1.04],
	"dice_felt": ["Effects", 2, 1.05],
	"dice_dice": ["Effects", 1, 1.05],
	"dice_rail": ["Effects", 2, 1.04],
	"dice_shake": ["Effects", 2, 1.03],
	"knock": ["Effects", 2, 1.04],
	"tap": ["Interface", 1, 1.02],
	"toggle": ["Interface", 1, 1.02],
	"open": ["Interface", 0, 1.03],
	"close": ["Interface", 0, 1.03],
	"tick": ["Interface", 2, 1.0],
	"turn": ["Interface", 3, 1.0],
	"bid": ["Interface", 2, 1.0],
	"trick": ["Interface", 2, 1.0],
	"trump": ["Interface", 3, 1.0],
	"nil": ["Interface", 3, 1.0],
	"bust": ["Interface", 3, 1.0],
	"invite": ["Interface", 4, 1.0],
	"message": ["Interface", 3, 1.0],
	"react": ["Interface", 3, 1.0],
	"hand_won": ["Interface", 4, 1.0],
	"hand_lost": ["Interface", 4, 1.0],
	"match_won": ["Interface", 5, 1.0],
	"match_lost": ["Interface", 5, 1.0],
}
const PLACES := ["Effects far left", "Effects left", "Effects", "Effects right", "Effects far right"]
const FULL := 0.8
const VOICES := 20
const GAP := 20
const BUDGET := 2000
const HUSH := {"Effects": -7.0, "Interface": 0.0, "Ambience": -12.0}

var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _ranks := PackedInt32Array()
var _ages := PackedInt32Array()
var _last := {}
var _count := 0
var _waiting: Array[String] = []
var _fire: AudioStreamPlayer
var _air := 0.0
var _hush := 0.0
var _away := false
var _talkers := {}


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	_ranks.resize(VOICES)
	_ages.resize(VOICES)
	_fire = AudioStreamPlayer.new()
	_fire.bus = "Ambience"
	add_child(_fire)
	Config.changed.connect(func(section: String):
		if section == "play":
			set_process(true))
	for event in EVENTS:
		var pool := AudioStreamRandomizer.new()
		pool.playback_mode = AudioStreamRandomizer.PLAYBACK_RANDOM_NO_REPEATS
		pool.random_pitch = EVENTS[event][2]
		pool.random_volume_offset_db = 0.8
		_streams[event] = pool
		_waiting.append(event)


func _exit_tree() -> void:
	for p in _players + [_fire]:
		p.stop()
		p.stream = null
	_streams.clear()


func _load() -> void:
	var began := Time.get_ticks_usec()
	while not _waiting.is_empty() and Time.get_ticks_usec() - began < BUDGET:
		var event := _waiting[-1]
		var pool: AudioStreamRandomizer = _streams[event]
		var path := "res://sounds/%s_%d.wav" % [event, pool.streams_count]
		if ResourceLoader.exists(path):
			pool.add_stream(-1, load(path))
		else:
			_waiting.pop_back()
	if _waiting.is_empty():
		_fire.stream = load("res://sounds/fire.ogg")
		ready_to_play.emit()


func loaded() -> bool:
	return _fire.stream != null


func play(event: String, strength := 1.0, at := Vector3.INF, rate := 1.0) -> void:
	if event in _waiting or strength <= 0.02 or _level("sound") <= 0.0:
		return
	var now := Time.get_ticks_msec()
	if now - int(_last.get(event, -GAP)) < GAP:
		return
	var about: Array = EVENTS[event]
	var i := _seat(about[1])
	if i < 0:
		return
	_last[event] = now
	_count += 1
	_ranks[i] = about[1]
	_ages[i] = _count
	var bus: String = about[0]
	if bus == "Effects" and at.is_finite():
		var heard := hear(at)
		bus = PLACES[int(heard.x)]
		strength *= heard.y
	var p := _players[i]
	p.stream = _streams[event]
	p.bus = bus
	p.pitch_scale = rate
	p.volume_db = linear_to_db(strength)
	p.play()


func hear(at: Vector3) -> Vector2:
	var camera := get_viewport().get_camera_3d()
	if camera == null or camera.is_position_behind(at):
		return Vector2(2, 1)
	var across := camera.unproject_position(at).x / maxf(get_viewport().get_visible_rect().size.x, 1.0) * 2.0 - 1.0
	var eye := camera.global_position
	return Vector2(clampi(roundi(across * 2.2) + 2, 0, 4), clampf(pow(eye.length() / maxf(eye.distance_to(at), 0.1), 1.5), 0.7, 1.2))


func _seat(rank: int) -> int:
	var worst := 0
	for i in VOICES:
		if not _players[i].playing:
			return i
		if _ranks[i] < _ranks[worst] or (_ranks[i] == _ranks[worst] and _ages[i] < _ages[worst]):
			worst = i
	return worst if _ranks[worst] <= rank else -1


func talking(seat: int, on: bool) -> void:
	if on:
		_talkers[seat] = true
	else:
		_talkers.erase(seat)
	set_process(true)


func silence() -> void:
	_talkers.clear()
	set_process(true)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_away = true
			_air = 0.0
			set_process(true)
			if _fire:
				_fire.stream_paused = true
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_away = true
			set_process(true)
		NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN:
			_away = false
			set_process(true)


func _level(key: String) -> float:
	return clampf(float(Config.get_value("play", key)) / FULL, 0.0, 1.0)


func _process(delta: float) -> void:
	if not _waiting.is_empty():
		_load()
	var quiet := 1.0 if not _talkers.is_empty() else 0.0
	_hush = move_toward(_hush, quiet, delta / (0.12 if quiet > _hush else 0.7))
	var warm := 1.0 if loaded() and not _away and _level("ambience") > 0.0 else 0.0
	_air = move_toward(_air, warm, delta / (1.8 if warm > _air else 0.35))
	if _air > 0.0:
		_fire.stream_paused = false
		if not _fire.playing:
			_fire.play()
	elif _fire.playing:
		_fire.stream_paused = true
	_set_bus("Effects", _level("sound"))
	_set_bus("Interface", _level("sound"))
	_set_bus("Ambience", pow(_level("ambience"), 1.5) * _air)
	set_process(_hush != quiet or _air != warm or not _waiting.is_empty())


func _set_bus(bus: String, level: float) -> void:
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(bus), linear_to_db(maxf(level, 0.0001)) + HUSH[bus] * _hush)


func buzz(ms := 12) -> void:
	if Config.get_value("play", "haptics"):
		Input.vibrate_handheld(ms, 0.4)
