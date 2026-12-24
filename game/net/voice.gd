class_name Voice
extends Node

signal talking(seat: int, on: bool)
signal changed
signal refused(message: String)

const RATE := 48000
const OUTPUT := "Voices"
const HEARD := "Heard"
const TABLE := "Effects"
const AUDIBLE := -55.0
const SETTLE := 600
const FRAME := 960
const LONGEST_LEAD := 9600
const DRIFT := 8192
const LOUDEST := 2.0
const ANDROID_MICROPHONE := "android.permission.RECORD_AUDIO"
const IOS_MICROPHONE := "appleembedded.permission.AUDIO_RECORD"
const ANSWER_SECONDS := 1.5

var seat := -1
var on := false
var mic_muted := false
var source: AudioStream = AudioStreamMicrophone.new()

var _link: Object
var _codec := VoiceCodec.new()
var _heard := AudioEffectCapture.new()
var _played := AudioEffectCapture.new()
var _bus := ""
var _mic: AudioStreamPlayer
var _closing: WeakRef
var _speakers := {}
var _muted := {}
var _volumes := {}
var _told := false
var _away := false
var _allowed := false
var _asking := false
var _dialog := false
var _speaking := false
var _lead := 3840
var _rattle := -SETTLE


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	set_process(false)
	_heard.buffer_length = 0.5
	_played.buffer_length = 0.5
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, "Microphone")
	_bus = AudioServer.get_bus_name(index)
	AudioServer.set_bus_mute(index, true)
	AudioServer.add_bus_effect(index, _heard)
	get_tree().on_request_permissions_result.connect(_answered, CONNECT_DEFERRED)


func _exit_tree() -> void:
	detach()
	AudioServer.remove_bus(AudioServer.get_bus_index(_bus))


func attach(link: Object) -> void:
	detach()
	_link = link
	_link.voice_packet.connect(_hear)


func detach() -> void:
	set_on(false)
	if is_instance_valid(_link):
		_link.voice_packet.disconnect(_hear)
	_link = null
	_muted.clear()
	_volumes.clear()
	seat = -1


func set_on(value: bool) -> void:
	value = value and _link != null
	if value == on:
		return
	on = value
	if on and not mic_muted:
		_ask()
	_update()
	changed.emit()


func set_mic_muted(value: bool) -> void:
	if value == mic_muted:
		return
	mic_muted = value
	if on and not mic_muted:
		_ask()
	_update()
	changed.emit()


func set_player_muted(player: int, value: bool) -> void:
	_muted[player] = value
	if value:
		_drop(player)


func is_player_muted(player: int) -> bool:
	return _muted.get(player, false)


func set_player_volume(player: int, value: float) -> void:
	_volumes[player] = clampf(value, 0.0, LOUDEST)
	if _speakers.has(player):
		_speakers[player].player.volume_db = linear_to_db(_volumes[player])


func get_player_volume(player: int) -> float:
	return _volumes.get(player, 1.0)


func forget_player(player: int) -> void:
	_drop(player)
	_muted.erase(player)
	_volumes.erase(player)


func is_live() -> bool:
	return _mic != null


func get_level() -> float:
	return _codec.get_level() if _mic else 0.0


func announce() -> void:
	_told = false
	_update()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_leave(true)
		NOTIFICATION_APPLICATION_RESUMED:
			_leave(false)
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_dialog = true
			if OS.has_feature("mobile"):
				_leave(true)
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_leave(false)


func _leave(value: bool) -> void:
	if value == _away:
		return
	_away = value
	_update()


func _ask() -> void:
	if _allowed or _asking:
		return
	var wanted := ""
	if source is AudioStreamMicrophone:
		if OS.has_feature("android"):
			wanted = ANDROID_MICROPHONE
		elif OS.has_feature("ios") and OS.get_version().to_int() >= 17:
			wanted = IOS_MICROPHONE
	_dialog = false
	if wanted.is_empty() or OS.request_permission(wanted):
		_allowed = true
		return
	_asking = true
	if wanted == IOS_MICROPHONE:
		get_tree().create_timer(ANSWER_SECONDS).timeout.connect(func():
			if _asking and not _dialog:
				_answered(IOS_MICROPHONE, false))


func _answered(permission: String, granted: bool) -> void:
	if not _asking or permission not in [ANDROID_MICROPHONE, IOS_MICROPHONE]:
		return
	_asking = false
	_allowed = granted
	if granted:
		_update()
	else:
		_refuse(tr("Nightfelt may not use the microphone. You can still listen. To talk, allow the microphone in your phone's settings."))


func _refuse(message: String) -> void:
	mic_muted = true
	_update()
	refused.emit(message)
	changed.emit()


func _update() -> void:
	var live := on and not _away
	if not (live and _allowed and not mic_muted):
		_close()
	if live != _told:
		_told = live
		VoiceCodec.use_voice_session(live)
		if is_instance_valid(_link):
			_link.set_voice(live)
	if not live:
		for player in _speakers.keys():
			_drop(player)
	set_process(live)


func _open() -> void:
	if _closing and _closing.get_ref():
		return
	_closing = null
	if source is AudioStreamMicrophone and AudioServer.set_input_device_active(true) != OK:
		_refuse(tr("The microphone could not be started. You can still listen."))
		return
	_codec.reset()
	_codec.set_rate(int(AudioServer.get_mix_rate()))
	_mic = AudioStreamPlayer.new()
	_mic.stream = source
	_mic.bus = _bus
	add_child(_mic)
	_mic.play()
	AudioServer.add_bus_effect(AudioServer.get_bus_index(HEARD), _played)
	_heard.clear_buffer()
	_played.clear_buffer()
	changed.emit()


func _close() -> void:
	if not _mic:
		return
	_codec.finish()
	_send()
	if _mic.has_stream_playback():
		_closing = weakref(_mic.get_stream_playback())
	_mic.stop()
	_mic.queue_free()
	_mic = null
	if source is AudioStreamMicrophone:
		AudioServer.set_input_device_active(false)
	var heard := AudioServer.get_bus_index(HEARD)
	for i in AudioServer.get_bus_effect_count(heard):
		if AudioServer.get_bus_effect(heard, i) == _played:
			AudioServer.remove_bus_effect(heard, i)
			break
	_show_speaking(false)
	changed.emit()


func _process(_delta: float) -> void:
	if _mic:
		_capture()
	elif _allowed and not mic_muted:
		_open()
	for player in _speakers.keys():
		if _speakers.has(player):
			_play(player)


func _capture() -> void:
	var table := AudioServer.get_bus_index(TABLE)
	var now := Time.get_ticks_msec()
	if maxf(AudioServer.get_bus_peak_volume_left_db(table, 0), AudioServer.get_bus_peak_volume_right_db(table, 0)) > AUDIBLE:
		_rattle = now
	_codec.set_wary(now - _rattle < SETTLE)
	var heard := _heard.get_frames_available()
	var played := _played.get_frames_available()
	var count := mini(heard, played)
	if count > 0:
		_codec.feed(_heard.get_buffer(count), _played.get_buffer(count))
	if absi(heard - played) > DRIFT:
		_heard.clear_buffer()
		_played.clear_buffer()
	_send()
	_show_speaking(_codec.is_speaking())


func _send() -> void:
	for packet in _codec.take_packets():
		if is_instance_valid(_link):
			_link.send_voice(packet)


func _show_speaking(value: bool) -> void:
	if value == _speaking:
		return
	_speaking = value
	talking.emit(seat, value)


func _hear(player: int, packet: PackedByteArray) -> void:
	if not _told or player == seat or is_player_muted(player):
		return
	if not _codec.push(player, packet) or _speakers.has(player):
		return
	var stream := AudioStreamGenerator.new()
	stream.mix_rate_mode = AudioStreamGenerator.MIX_RATE_CUSTOM
	stream.mix_rate = RATE
	stream.buffer_length = 0.25
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = OUTPUT
	p.volume_db = linear_to_db(get_player_volume(player))
	add_child(p)
	p.play()
	var room: AudioStreamGeneratorPlayback = p.get_stream_playback()
	_speakers[player] = {"player": p, "room": room, "size": room.get_frames_available(), "talking": false}


func _play(player: int) -> void:
	var s: Dictionary = _speakers[player]
	if s.talking and s.room.get_frames_available() >= s.size:
		_lead = mini(_lead + FRAME, LONGEST_LEAD)
	while s.size - s.room.get_frames_available() < _lead:
		var sound := _codec.pull(player)
		if sound.is_empty():
			break
		s.room.push_buffer(sound)
	var now := _codec.is_talking(player)
	if now != s.talking:
		s.talking = now
		talking.emit(player, now)


func _drop(player: int) -> void:
	_codec.forget(player)
	if not _speakers.has(player):
		return
	var s: Dictionary = _speakers[player]
	_speakers.erase(player)
	s.player.stop()
	s.player.queue_free()
	if s.talking:
		talking.emit(player, false)
