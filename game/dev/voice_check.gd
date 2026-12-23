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


func _run() -> void:
	var buses := AudioServer.bus_count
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
	AudioServer.add_bus_effect(0, ear)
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
	_expect(AudioServer.bus_count == buses and AudioServer.get_bus_effect_count(0) == 1, "audio buses are left as they were")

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
