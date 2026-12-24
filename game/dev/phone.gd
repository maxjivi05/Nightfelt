extends Node

const PATIENCE := 40.0

var main: Node
var args := {}
var faults := 0
var _paused := false
var _resumed := false


func _fault(text: String) -> void:
	faults += 1
	print("PHONE FAULT ", text)


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _until(test: Callable, what: String, limit := PATIENCE) -> bool:
	var end := Time.get_ticks_msec() + limit * 1000.0
	while not test.call():
		if Time.get_ticks_msec() > end:
			_fault("timed out waiting for " + what)
			return false
		await get_tree().process_frame
	return true


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_paused = true
			print("PHONE paused")
		NOTIFICATION_APPLICATION_RESUMED:
			_resumed = true
			print("PHONE resumed")


func _show(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var picture := get_viewport().get_texture().get_image()
	if args.has("shots"):
		picture.save_png("%s/%s.png" % [args.shots, tag])
	var small := picture.duplicate() as Image
	small.convert(Image.FORMAT_L8)
	small.resize(64, 64, Image.INTERPOLATE_BILINEAR)
	var levels := {}
	for value in small.get_data():
		levels[value] = true
	if levels.size() < 12:
		_fault("%s looks blank, %d gray levels" % [tag, levels.size()])
	var began := Engine.get_frames_drawn()
	var at := Time.get_ticks_msec()
	await _wait(1.0)
	var rate := (Engine.get_frames_drawn() - began) * 1000.0 / (Time.get_ticks_msec() - at)
	var view := get_viewport().get_visible_rect().size
	print("PHONE %s %.0fx%.0f, window %s, safe %s, margins %s, %.0f fps" % [tag, view.x, view.y, DisplayServer.window_get_size(), DisplayServer.get_display_safe_area(), Kit.safe_margins(view), rate])
	if args.has("hold"):
		print("PHONE READY ", tag)
		await _until(func(): return FileAccess.file_exists("user://go_" + tag), "the picture of " + tag, 180.0)


func _turn(landscape: bool) -> void:
	if not OS.has_feature("mobile"):
		var parts := str(args.get("size", "%dx%d" % [get_window().size.x, get_window().size.y])).split("x")
		var size := Vector2i(int(parts[0]), int(parts[1]))
		var long := maxi(size.x, size.y)
		var short := mini(size.x, size.y)
		get_window().min_size = Vector2i.ZERO
		get_window().size = Vector2i(long, short) if landscape else Vector2i(short, long)
	else:
		DisplayServer.screen_set_orientation(DisplayServer.SCREEN_LANDSCAPE if landscape else DisplayServer.SCREEN_PORTRAIT)
	await _until(func():
		var v := get_viewport().get_visible_rect().size
		return (v.x > v.y) == landscape, "the turn to " + ("landscape" if landscape else "portrait"), 10.0)
	await _wait(1.0)


func _screens(way: String) -> void:
	if not main.home:
		main.show_home()
	await _wait(2.5)
	await _show("home_" + way)
	main.home.open_settings.emit()
	await _wait(1.0)
	await _show("settings_" + way)
	main._clear_sheets()
	await _wait(0.5)
	main.home._setup()
	await _wait(1.0)
	await _show("setup_" + way)
	main._clear_sheets()
	var home: Node = main.home
	home.vanish(func(): main.start("spades", 4, Games.defaults("spades")))
	await _until(func(): return main.game != null and main.game.human, "the deal")
	await _wait(1.0)
	await _show("cards_" + way)
	main.leave()
	await _wait(0.5)
	home = main.home
	home.vanish(func(): main.start("ten_thousand", 2, Games.defaults("ten_thousand"), null, true))
	await _until(func(): return main.game != null and main.game.is_dice(), "the dice")
	await _wait(5.0)
	await _show("dice_" + way)
	main.leave()


func _traced() -> void:
	if not Tracer.supported():
		print("PHONE no compute rays on this renderer")
		return
	var before = Config.get_value("graphics", "ray_tracing")
	main.home.vanish(func(): main.start("ten_thousand", 2, Games.defaults("ten_thousand"), null, true))
	await _until(func(): return main.game != null and main.game.is_dice(), "the dice")
	Config.put("graphics", "ray_tracing", 1)
	await _wait(6.0)
	await _show("rays")
	Config.put("graphics", "ray_tracing", before)
	main.leave()
	await _wait(0.5)


func _typing() -> void:
	var sheet := RoomSheet.new("spades", 4, Games.defaults("spades"))
	Kit.open(sheet)
	await _wait(0.8)
	var fields := sheet.find_children("*", "LineEdit", true, false)
	if fields.is_empty():
		_fault("no text field to type in")
	else:
		fields[0].grab_focus()
		fields[0].edit()
		await _wait(2.5)
		print("PHONE keyboard height ", DisplayServer.virtual_keyboard_get_height())
	await _show("keyboard")
	DisplayServer.virtual_keyboard_hide()
	main._clear_sheets()
	await _wait(1.0)


func _sound() -> void:
	print("PHONE audio driver %s, %d Hz, output %s" % [AudioServer.get_driver_name(), AudioServer.get_mix_rate(), AudioServer.output_device])
	var meter := AudioEffectCapture.new()
	AudioServer.add_bus_effect(0, meter)
	for on in [true, false]:
		if not VoiceCodec.use_voice_session(on):
			_fault("the audio session refused the change")
		var started := AudioServer.set_input_device_active(true) if on else OK
		await _wait(0.5)
		meter.clear_buffer()
		await _wait(1.0)
		print("PHONE session %s, microphone %s, mixed %d frames" % ["voice" if on else "game", error_string(started), meter.get_frames_available()])
		if meter.get_frames_available() == 0:
			_fault("the mixer stopped")
		if on:
			AudioServer.set_input_device_active(false)
			if not VoiceCodec.use_voice_session(false) or not VoiceCodec.use_voice_session(true):
				_fault("the audio session refused a quick change")
	AudioServer.remove_bus_effect(0, AudioServer.get_bus_effect_count(0) - 1)


func run() -> void:
	print("PHONE %s %s, %s, %s on %s, driver %s, dpi %d, scale %.2f" % [OS.get_model_name(), OS.get_version(), OS.get_name(), RenderingServer.get_current_rendering_method(), RenderingServer.get_video_adapter_name(), RenderingServer.get_current_rendering_driver_name(), DisplayServer.screen_get_dpi(), get_window().content_scale_factor])
	main.show_home()
	await _wait(1.0)
	await _turn(false)
	await _screens("portrait")
	await _wait(0.5)
	await _typing()
	await _turn(true)
	await _screens("landscape")
	await _wait(0.5)
	await _turn(false)
	await _traced()
	await _sound()
	if args.has("hold"):
		print("PHONE SUSPEND")
		await _until(func(): return _paused and _resumed, "suspend and resume")
		await _wait(1.0)
		await _show("resumed")
	print("PHONE DONE faults=%d" % faults)
