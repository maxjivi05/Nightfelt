extends SceneTree

const LOUDEST := 0.72
const NEAR := 0.0025
const BAND := 1.5

var failures := 0


func _init() -> void:
	_run.call_deferred()


func _expect(ok: bool, what: String) -> void:
	print("ok   " if ok else "FAIL ", what)
	if not ok:
		failures += 1


func _scripts(path: String) -> Array:
	var out := []
	for f in DirAccess.get_files_at(path):
		if f.ends_with(".gd"):
			out.append(path.path_join(f))
	for d in DirAccess.get_directories_at(path):
		if d not in ["dev", "addons"] and not d.begins_with("."):
			out.append_array(_scripts(path.path_join(d)))
	return out


func _used() -> Dictionary:
	var call := RegEx.create_from_string("Sound\\.play(?:\\.bind)?\\(([^,\\n]*)")
	var word := RegEx.create_from_string("(?<!== )\"(\\w+)\"")
	var out := {}
	for path in _scripts("res://"):
		for found in call.search_all(FileAccess.get_file_as_string(path)):
			for name in word.search_all(found.get_string(1)):
				out[name.get_string(1)] = true
	return out


func _decode(stream: AudioStream, frames: int) -> PackedVector2Array:
	var playback := stream.instantiate_playback()
	playback.start()
	return playback.mix_audio(AudioServer.get_mix_rate() / 48000.0, frames)


func _measure(x: PackedVector2Array) -> Dictionary:
	var top := 0.0
	var sum := Vector2.ZERO
	var step := 4800
	var blocks := PackedFloat64Array()
	var power := 0.0
	var a1 := Vector2.ZERO
	var a2 := Vector2.ZERO
	var b1 := Vector2.ZERO
	var b2 := Vector2.ZERO
	var c1 := Vector2.ZERO
	var c2 := Vector2.ZERO
	for i in x.size():
		var v := x[i]
		top = maxf(top, maxf(absf(v.x), absf(v.y)))
		sum += v
		var b := 1.53512485958697 * v - 2.69169618940638 * a1 + 1.19839281085285 * a2 + 1.69065929318241 * b1 - 0.73248077421585 * b2
		var c := b - 2.0 * b1 + b2 + 1.99004745483398 * c1 - 0.99007225036621 * c2
		a2 = a1
		a1 = v
		b2 = b1
		b1 = b
		c2 = c1
		c1 = c
		power += c.length_squared()
		if (i + 1) % step == 0 or i == x.size() - 1:
			blocks.append(power)
			power = 0.0
	var best := 0.0
	for i in maxi(blocks.size() - 3, 1):
		var part := 0.0
		for k in range(i, mini(i + 4, blocks.size())):
			part += blocks[k]
		best = maxf(best, part / (step * 4))
	var total := 0.0
	for p in blocks:
		total += p
	return {"peak": top, "offset": maxf(absf(sum.x), absf(sum.y)) / maxi(x.size(), 1), "loudness": -0.691 + 10.0 * log(maxf(best, 1e-12)) / log(10.0), "average": -0.691 + 10.0 * log(maxf(total / maxi(x.size(), 1), 1e-12)) / log(10.0)}


func _files(sound: Node, plan: Dictionary) -> void:
	var peak := 0.0
	var offset := 0.0
	var edge := 0.0
	var wide := 0.0
	var short := []
	var uneven := []
	var bytes := 0
	for event in plan.sounds:
		var pool: AudioStreamRandomizer = sound._streams[event]
		if pool.streams_count != int(plan.sounds[event].count):
			short.append(event)
		for i in pool.streams_count:
			var wav: AudioStreamWAV = pool.get_stream(i)
			bytes += wav.data.size()
			var raw := FileAccess.get_file_as_bytes("res://sounds/%s_%d.wav" % [event, i])
			var width := 4 if wav.stereo else 2
			for at in [44, 44 + width - 2, raw.size() - width, raw.size() - 2]:
				edge = maxf(edge, absf(raw.decode_s16(at)))
			var x := _decode(wav, (raw.size() - 44) / width)
			var m := _measure(x)
			peak = maxf(peak, m.peak)
			offset = maxf(offset, m.offset)
			wide = maxf(wide, maxf(x[0].length(), x[-1].length()))
			if absf(m.loudness - plan.sounds[event].loudness) > BAND:
				uneven.append("%s_%d %.1f" % [event, i, m.loudness])
	print("table sounds: %d KB in memory, highest peak %.2f, largest offset %.5f" % [bytes / 1024, peak, offset])
	_expect(short.is_empty(), "every variation is there %s" % [short])
	_expect(peak < LOUDEST, "nothing clips")
	_expect(offset < 0.0005, "no offset")
	_expect(edge == 0.0 and wide < NEAR, "files start and end in silence (%.4f after decoding)" % wide)
	_expect(uneven.is_empty(), "loudness is on target %s" % [uneven])


func _loop(fire: AudioStream, plan: Dictionary) -> void:
	var length := roundi(fire.get_length() * 48000)
	var x := _decode(fire, length + 48000)
	var steps := PackedFloat32Array()
	for i in range(length - 24000, length + 24000):
		steps.append((x[i] - x[i - 1]).length())
	var seam := steps[24000]
	steps.sort()
	var same := 0.0
	var loud := 0.0
	for i in range(480, 24000):
		same += (x[i] - x[i + length]).length_squared()
		loud += x[i].length_squared()
	var m := _measure(x.slice(0, length))
	print("ambience: %.1f s, %.1f LUFS, peak %.3f, step at the seam %.5f against a usual %.5f" % [fire.get_length(), m.average, m.peak, seam, steps[24000]])
	_expect(fire.loop and length >= 60 * 48000, "ambience loops for a minute or more")
	_expect(seam <= steps[47000], "the seam is no larger than the steps around it")
	_expect(same < loud * 0.01, "the second pass follows the first")
	_expect(absf(m.average - plan.fire) < BAND and m.peak < 0.2, "ambience stays quiet")


func _engine(sound: Node) -> void:
	for pair in [["Heard", "Master"], ["Voices", "Heard"], ["Interface", "Heard"], ["Effects", "Master"], ["Ambience", "Master"]]:
		_expect(AudioServer.get_bus_send(AudioServer.get_bus_index(pair[0])) == pair[1], "%s goes to %s" % pair)
	for place in sound.PLACES:
		if AudioServer.get_bus_index(place) < 0:
			_expect(false, place + " exists")
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.look_at_from_position(Vector3(0, 12, 6), Vector3.ZERO)
	camera.current = true
	await process_frame
	var spots := [-3, 0, 3].map(func(x): return int(sound.hear(Vector3(x, 0, 0)).x))
	_expect(spots[0] < 2 and spots[1] == 2 and spots[2] > 2, "sounds come from where they happen %s" % [spots])
	_expect(sound.hear(Vector3(0, 0, 3)).y > sound.hear(Vector3(0, 0, -3)).y, "near is louder than far")
	camera.queue_free()
	await create_timer(1.5).timeout
	for i in sound.VOICES:
		sound._last.clear()
		sound.play("match_won", 0.1)
	sound.play("lift")
	var busy: Array = sound._players.filter(func(p): return p.playing and p.stream == sound._streams.lift)
	_expect(busy.is_empty(), "a small sound never cuts off an important one")
	sound._last.clear()
	sound.play("match_lost", 0.1)
	_expect(sound._players.any(func(p): return p.stream == sound._streams.match_lost), "an important sound takes the oldest place")
	for p in sound._players:
		p.stop()
	var effects := AudioServer.get_bus_index("Effects")
	var ambience := AudioServer.get_bus_index("Ambience")
	var before := [AudioServer.get_bus_volume_db(effects), AudioServer.get_bus_volume_db(ambience)]
	_expect(sound._fire.playing and not sound._fire.stream_paused, "ambience plays")
	sound.talking(2, true)
	await create_timer(0.4).timeout
	var under := [AudioServer.get_bus_volume_db(effects), AudioServer.get_bus_volume_db(ambience)]
	sound.talking(2, false)
	await create_timer(1.0).timeout
	print("volume before %s, while talking %s" % [before, under])
	_expect(under[0] < before[0] - 6 and under[1] < before[1] - 10 and is_equal_approx(AudioServer.get_bus_volume_db(effects), before[0]), "sounds step back while somebody talks")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await create_timer(0.7).timeout
	_expect(sound._fire.stream_paused, "ambience pauses when the game is not in front")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await create_timer(0.2).timeout
	_expect(not sound._fire.stream_paused, "ambience comes back")


func _saved(config: GDScript) -> void:
	var path := "user://settings.json"
	var had := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	var got := []
	for play in [{"sound": 0.0}, {"sound": 0.4}, {"sound": 0.0, "ambience": 0.8}]:
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(JSON.stringify({"play": play}))
		f.close()
		var c: Node = config.new()
		c._ready()
		got.append([float(c.data.play.sound), float(c.data.play.ambience)])
		c.free()
	if had == "":
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	else:
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(had)
		f.close()
	_expect(got == [[0.0, 0.0], [0.4, 0.4], [0.0, 0.8]], "older settings carry over %s" % [got])


func _run() -> void:
	await process_frame
	var sound := root.get_node("Sound")
	var config := root.get_node("Config")
	config.persist = false
	config.data.play.sound = 0.8
	config.data.play.ambience = 0.4
	config.changed.emit("play")
	if not sound.loaded():
		await sound.ready_to_play
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://dev/sounds.json"))
	var used := _used()
	var unknown := used.keys().filter(func(n): return n not in sound.EVENTS)
	var idle: Array = sound.EVENTS.keys().filter(func(n): return n not in used)
	_expect(unknown.is_empty() and plan.sounds.keys() == sound.EVENTS.keys(), "every sound the game asks for exists %s" % [unknown])
	_expect(idle.is_empty(), "every sound is used %s" % [idle])
	_files(sound, plan)
	_loop(sound._fire.stream, plan)
	await _engine(sound)
	_saved(config.get_script())
	print("sound: %d failed" % failures if failures else "sound: all passed")
	quit(1 if failures else 0)
