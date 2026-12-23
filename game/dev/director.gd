extends Node

var main: Node
var args := {}


func _ready() -> void:
	run.call_deferred()


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _shot(tag := "") -> void:
	await RenderingServer.frame_post_draw
	var path: String = args.get("out", "shot.png")
	if tag != "":
		path = path.replace(".png", "_%s.png" % tag)
	get_viewport().get_texture().get_image().save_png(path)


func run() -> void:
	seed(3)
	if args.has("level"):
		Config.data.play.level = int(args.level)
	if args.has("speed"):
		Config.data.play.speed = int(args.speed)
	if args.has("soak"):
		await _soak()
		get_tree().quit()
		return
	if args.has("resume"):
		await _resume()
		get_tree().quit()
		return
	var screen: String = args.get("screen", "home")
	if screen in ["home", "setup", "settings", "rules", "stats", "credits"]:
		main.show_home()
		main.home._goal = float(args.get("at", 0))
		main.home._at = main.home._goal
		main.home._name()
		await _wait(0.4)
		match screen:
			"setup":
				main.home._setup()
			"settings":
				main.root.add_child(SettingsSheet.new(args.get("tab", "graphics")))
			"rules":
				main.home._rules()
			"stats":
				main.home._stats()
			"credits":
				var c := CreditsSheet.new()
				main.root.add_child(c)
				if args.has("full"):
					c._licences()
		await _wait(1.0)
		await _shot()
		get_tree().quit()
		return
	var players := int(args.get("players", 4))
	main.start(screen, players, Games.defaults(screen), null, args.has("auto"))
	var times := str(args.get("times", "6")).split(",")
	var began := Time.get_ticks_msec()
	for t in times:
		while (Time.get_ticks_msec() - began) / 1000.0 < float(t):
			await get_tree().process_frame
			if main.game and main.game.human and args.has("play") and int(Time.get_ticks_msec() / 400) % 2 == 0:
				_human()
		await _shot("" if times.size() == 1 else t)
	get_tree().quit()


func _human() -> void:
	var g: Match = main.game
	var c := g.engine.candidates()
	if not c.is_empty() and g.view.phase not in str(args.get("stop", "none")).split(","):
		g.submit(c[0])


func _soak() -> void:
	Engine.time_scale = 1.0
	Config.data.play.speed = 2
	Config.data.play.level = 0
	for kind in (str(args.soak).split(",") if args.soak != "1" else Games.ORDER):
		var info: Dictionary = Games.INFO[kind]
		main.start(kind, info.players[-1], Games.defaults(kind), null, true)
		var g: Match = main.game
		g.speed = 40.0
		var done := [0]
		g.hand_finished.connect(func(): done[0] += 1)
		var began := Time.get_ticks_msec()
		var hands := 0
		while hands < int(args.get("hands", 3)) and Time.get_ticks_msec() - began < 90000:
			await get_tree().process_frame
			if done[0] > hands:
				hands = done[0]
				if g.engine.match_over():
					break
				await _wait(0.7)
				for c in main.hud.get_children():
					if c is Sheet:
						c.close()
				g.proceed()
		print("SOAK %s hands=%d mismatches=%d" % [kind, hands, g.mismatches])
		await _wait(0.6)
		main._drop_table()
		await _wait(0.1)


func _until_human(limit: float) -> bool:
	var left := limit
	while left > 0.0:
		if main.game.human:
			return true
		if main.game.engine.hand_over():
			return false
		await get_tree().process_frame
		left -= get_process_delta_time()
	return false


func _resume() -> void:
	Config.data.play.speed = 2
	Config.data.play.level = 0
	for kind in Games.ORDER:
		main.start(kind, Games.INFO[kind].players[-1], Games.defaults(kind))
		for turns in [0, 2, 5, 40]:
			for i in turns:
				if not await _until_human(30.0):
					break
				_human()
				await get_tree().process_frame
			await _until_human(30.0)
			await _wait(1.2)
			var g: Match = main.game
			var before := g.engine.view()
			var saved = JSON.parse_string(JSON.stringify({"engine": g.engine.save_state(), "people": g.people}))
			main._drop_table()
			await _wait(0.3)
			main.start(saved.engine.kind, int(saved.engine.players), saved.engine.options, saved)
			await _wait(1.5)
			var after: Dictionary = main.game.engine.view()
			var same: bool = JSON.stringify(before) == JSON.stringify(after)
			var ready: bool = main.hud._actions != null or main.hud._panel != null or main.game.view.phase == "play"
			var sheets := get_tree().get_nodes_in_group("sheets").size()
			var over: bool = main.game.engine.hand_over()
			print("RESUME %s after=%d phase=%s same=%s usable=%s over=%s sheets=%d" % [kind, turns, after.phase, same, sheets == 1 if over else ready, over, sheets])
			if over:
				break
		main._drop_table()
		await _wait(0.4)
