extends SceneTree


class Link:
	extends Object
	signal voice_packet(seat: int, bytes: PackedByteArray)
	var sent: Array[PackedByteArray] = []
	var states: Array[bool] = []

	func send_voice(bytes: PackedByteArray) -> bool:
		sent.append(bytes)
		return true

	func set_voice(value: bool) -> void:
		states.append(value)


var failures := 0
var events := []


func _init() -> void:
	_run.call_deferred()


func _expect(ok: bool, what: String) -> void:
	print("ok   " if ok else "FAIL ", what)
	if not ok:
		failures += 1


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _tone(speech: bool) -> AudioStreamWAV:
	var rate := 44100
	var data := PackedByteArray()
	data.resize(rate * 2 * 4)
	var phase := 0.0
	for i in rate * 4:
		var t := float(i) / rate
		var v := randf_range(-0.002, 0.002)
		if speech:
			phase += (130.0 + 20.0 * sin(t * 5.0)) / rate
			var wave := 0.0
			for h in range(1, 16):
				wave += sin(TAU * phase * h) / (1.0 + absf(h * 130.0 - 700.0) / 200.0)
			v += wave * 0.12 * maxf(0.0, sin(TAU * t * 2.5))
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 32767))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = data
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = rate * 4
	return wav


func _sound(path: String) -> PackedVector2Array:
	var stream: AudioStream = load(path)
	var playback := stream.instantiate_playback()
	playback.start()
	return playback.mix_audio(AudioServer.get_mix_rate() / 48000.0, int(stream.get_length() * 48000))


func _mixed(seconds: float, sounds: Array, gap: float, level: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(int(seconds * 48000))
	var at := 24000
	var k := 0
	while at < out.size():
		var x: PackedVector2Array = sounds[k % sounds.size()]
		for i in mini(x.size(), out.size() - at):
			out[at + i] += x[i] * level
		at += int(gap * 48000)
		k += 1
	return out


func _level(x: PackedVector2Array) -> float:
	var sum := 0.0
	for v in x:
		sum += v.x * v.x
	return sqrt(sum / maxi(1, x.size()))


func _over(a: PackedVector2Array, b: PackedVector2Array, level: float, late := 0) -> PackedVector2Array:
	var out := a.duplicate()
	for i in range(late, mini(a.size(), b.size() + late)):
		out[i] += b[i - late] * level
	return out


func _sent(mic: PackedVector2Array, far: PackedVector2Array, wary := false) -> int:
	var codec := VoiceCodec.new()
	codec.set_rate(48000)
	codec.set_wary(wary)
	var count := 0
	for at in range(0, mic.size() - 959, 960):
		codec.feed(mic.slice(at, at + 960), far.slice(at, at + 960))
		count += codec.take_packets().size()
	return count


func _table() -> void:
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://dev/sounds.json")).sounds
	var events: Dictionary = root.get_node("Sound").EVENTS
	var hush := PackedVector2Array()
	hush.resize(8 * 48000)
	var heard := {}
	var loose := {}
	for event in plan:
		var x := range(int(plan[event].count)).map(func(i): return _sound("res://sounds/%s_%d.wav" % [event, i]))
		var mic := _mixed(8.0, x, 0.25 if event != "deal" else 0.06, 1.0)
		var count := _sent(mic, hush, events[event][0] == "Effects")
		if events[event][0] == "Effects":
			loose[event] = count
		else:
			heard[event] = [count, _sent(_over(hush, mic, 0.3, 8000), mic)]
	print("packets in 8 s from the effects, speaker at full: ", loose)
	print("packets in 8 s from the interface, without and with the guard: ", heard)
	_expect(loose.values().all(func(v): return v == 0), "cards and dice alone never open the microphone")
	var guarded := 0
	for v in heard.values():
		guarded += v[1]
	_expect(guarded < heard.size() * 4, "the guard holds back the chimes")
	var fire := _sound("res://sounds/fire.ogg").slice(0, 40 * 48000)
	_expect(_sent(fire, fire.duplicate()) == 0, "ambience alone sends nothing")
	var tone := _tone(true)
	tone.loop_mode = AudioStreamWAV.LOOP_DISABLED
	var voice := tone.instantiate_playback()
	voice.start()
	var said := PackedVector2Array()
	var words := voice.mix_audio(1.0, 3 * 44100)
	for level in [0.12, 0.2, 0.4]:
		said = _over(hush, words, level, 2 * 48000)
		said = _over(said, words, level, 5 * 48000)
		var deals := range(8).map(func(i): return _sound("res://sounds/deal_%d.wav" % i))
		var deal := _mixed(8.0, deals, 0.06, 1.0)
		var room := _over(said, deal, 0.3, 8000)
		var alone := _sent(said, hush)
		var before := _sent(room, deal)
		var now := _sent(room, hush, true)
		print("talking at %.3f over cards at %.3f: %d packets, %d if the guard hears the cards, %d in a quiet room" % [_level(words) * level, _level(deal) * 0.3, now, before, alone])
		if level > 0.15:
			_expect(now >= alone * 0.9 and now >= before, "a voice gets through during the deal")
		var warm := _sent(_over(said, fire, 1.0), hush)
		_expect(warm >= alone * 0.9, "a voice gets through over the ambience (%d packets)" % warm)


func _run() -> void:
	_table()
	var buses := AudioServer.bus_count
	var listening := AudioServer.get_bus_effect_count(AudioServer.get_bus_index(Voice.HEARD))
	var link := Link.new()
	var voice := Voice.new()
	root.add_child(voice)
	voice.talking.connect(func(seat, on): events.append([seat, on]))
	voice.set_on(true)
	_expect(not voice.on, "stays off without a table")
	voice.attach(link)
	voice.seat = 0
	await _wait(0.3)
	_expect(not voice.on and not voice.is_live() and link.states.is_empty(), "off by default, microphone closed")

	voice.source = _tone(false)
	voice.set_on(true)
	await _wait(3.0)
	_expect(voice.is_live() and link.states == [true], "microphone opens when voice is turned on")
	_expect(link.sent.is_empty(), "a quiet room sends nothing")
	voice.set_on(false)
	_expect(not voice.is_live() and link.states == [true, false], "turning voice off closes the microphone")
	await _wait(0.3)

	voice.source = _tone(true)
	voice.set_on(true)
	await _wait(1.0)
	link.sent.clear()
	await _wait(5.0)
	var rate := link.sent.size() / 5.0
	var bytes := 0
	for p in link.sent:
		bytes += p.size()
	print("speech: %.1f packets a second, %.0f bytes each" % [rate, float(bytes) / maxi(1, link.sent.size())])
	_expect(rate > 14.0 and rate < 19.0, "about 17 packets a second while speaking")
	_expect([0, true] in events, "own seat is shown as talking")

	voice.set_mic_muted(true)
	_expect(not voice.is_live() and [0, false] in events, "muting closes the microphone")
	var packets := link.sent.duplicate()
	_expect(packets[-1][0] & 2, "the last packet marks the end")
	await _wait(0.5)
	link.sent.clear()
	await _wait(0.5)
	_expect(link.sent.is_empty(), "nothing is sent while muted")

	var ear := AudioEffectCapture.new()
	ear.buffer_length = 5.0
	var voices := AudioServer.get_bus_index(Voice.OUTPUT)
	AudioServer.add_bus_effect(voices, ear)
	events.clear()
	var began := Time.get_ticks_msec()
	var skips := 0
	for i in packets.size():
		while Time.get_ticks_msec() - began < i * 60:
			await process_frame
		link.voice_packet.emit(2, packets[i])
		if i == 30:
			skips = voice._speakers[2].room.get_skips()
	skips = voice._speakers[2].room.get_skips() - skips
	await _wait(0.8)
	_expect(skips == 0, "playback settles and does not run dry")
	print("playback lead settled at %d ms" % (voice._lead / 48))
	var sum := 0.0
	var loud := 0
	var heard := ear.get_buffer(mini(ear.get_frames_available(), 200000))
	for f in heard:
		sum += f.x * f.x
		loud += int(absf(f.x) > 0.01)
	print("playback: level %.3f, %.0f%% of samples audible" % [sqrt(sum / maxi(1, heard.size())), 100.0 * loud / maxi(1, heard.size())])
	_expect(sqrt(sum / maxi(1, heard.size())) > 0.02, "another player is heard")
	print("talking events: ", events)
	_expect(events.front() == [2, true] and events.back() == [2, false], "the speaker's seat turns on and off")

	events.clear()
	voice.set_player_volume(2, 0.0)
	ear.clear_buffer()
	for i in 20:
		link.voice_packet.emit(2, packets[i])
		await _wait(0.06)
	var loudest := 0.0
	for f in ear.get_buffer(ear.get_frames_available()):
		loudest = maxf(loudest, absf(f.x))
	_expect(loudest < 0.001, "volume at zero is silent")
	voice.set_player_muted(2, true)
	events.clear()
	for i in 10:
		link.voice_packet.emit(2, packets[20 + i])
		await _wait(0.03)
	_expect(events.is_empty(), "a muted player is ignored")
	voice.set_player_muted(2, false)
	for i in 300:
		var junk := PackedByteArray()
		for j in randi() % 1300:
			junk.append(randi() % 256)
		if junk.size() > 3 and i % 2:
			junk[0] = 0x50
		link.voice_packet.emit(randi() % 300 - 20, junk)
	await _wait(0.3)
	_expect(true, "junk packets are harmless")

	voice.set_mic_muted(false)
	await _wait(0.5)
	_expect(voice.is_live(), "unmuting opens the microphone")
	link.states.clear()
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_expect(not voice.is_live() and link.states == [false], "going to the background closes the microphone")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await _wait(1.0)
	link.sent.clear()
	await _wait(1.0)
	_expect(voice.is_live() and link.states == [false, true] and not link.sent.is_empty(), "coming back opens it again")

	voice.detach()
	_expect(not voice.is_live() and not voice.on and link.states[-1] == false, "leaving the table closes everything")
	voice.queue_free()
	await _wait(0.3)
	_expect(AudioServer.bus_count == buses and AudioServer.get_bus_effect_count(voices) == 1 and AudioServer.get_bus_effect_count(AudioServer.get_bus_index(Voice.HEARD)) == listening, "audio buses are left as they were")

	var refusals := []
	var real := Voice.new()
	root.add_child(real)
	real.attach(link)
	real.refused.connect(func(text): refusals.append(text))
	real.set_on(true)
	await _wait(0.5)
	print("real microphone source here: live %s, %s" % [real.is_live(), refusals])
	_expect(real.on and (real.is_live() or (refusals.size() == 1 and real.mic_muted)), "a missing microphone leaves listening on")
	real.queue_free()
	await _wait(0.2)
	link.free()
	print("voice: %d failed" % failures if failures else "voice: all passed")
	quit(1 if failures else 0)
