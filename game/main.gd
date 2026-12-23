extends Node

var world: World
var layer: CanvasLayer
var root: Control
var home: Home
var game: Match
var hud: Hud
var fps: Label
var _last := {}
var _gpu := 0.0
var _backed := -1000


func _ready() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
		if a.begins_with("set:"):
			Config.persist = false
			Config.data.graphics[kv[0].substr(4)] = float(kv[1])
	_scale_ui()
	world = World.new()
	add_child(world)
	layer = CanvasLayer.new()
	add_child(layer)
	root = Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	fps = Kit.label("", 28, Kit.MUTED)
	fps.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	fps.grow_horizontal = Control.GROW_DIRECTION_BOTH
	fps.grow_vertical = Control.GROW_DIRECTION_BEGIN
	Kit.pill(fps)
	layer.add_child(fps)
	get_viewport().size_changed.connect(_resize)
	_resize()
	if args.has("out") or args.has("tour") or args.has("soak"):
		Config.persist = false
		var d: Node = load("res://dev/director.gd").new()
		d.set("main", self)
		d.set("args", args)
		add_child(d)
		return
	show_home()


func _scale_ui() -> void:
	var dpi := DisplayServer.screen_get_dpi()
	if OS.has_feature("mobile") and dpi > 0:
		var short := minf(DisplayServer.window_get_size().x, DisplayServer.window_get_size().y) / dpi
		get_window().content_scale_factor = clampf(2.9 / maxf(short, 0.1), 0.62, 1.0)


func _resize() -> void:
	var v := get_viewport().get_visible_rect().size
	world.frame(v)


func _process(_delta: float) -> void:
	var show := int(Config.get_value("graphics", "show_fps")) > 0
	var vp := get_viewport().get_viewport_rid()
	if show != fps.visible or fps.text == "":
		fps.visible = show
		RenderingServer.viewport_set_measure_render_time(vp, show)
	if show:
		_gpu = lerpf(_gpu, RenderingServer.viewport_get_measured_render_time_gpu(vp), 0.05)
		var rays := world.tracer.cost() if world.tracer else 0.0
		fps.text = "%d fps  GPU %.1f ms" % [Engine.get_frames_per_second(), _gpu]
		if rays > 0.0:
			fps.text += "  Rays %.1f ms" % rays


func show_home() -> void:
	home = Home.new(world)
	root.add_child(home)
	home.chosen.connect(start)
	home.resumed.connect(func():
		var saved = Config.load_match()
		start(saved.engine.kind, int(saved.engine.players), saved.engine.options, saved))
	home.open_settings.connect(func(): root.add_child(SettingsSheet.new()))


func start(kind: String, players: int, options: Dictionary, saved = null, auto := false) -> void:
	home = null
	_last = {"kind": kind, "players": players, "options": options}
	game = Match.new()
	game.autoplay = auto
	add_child(game)
	game.seats = players
	game.kind = kind
	game.world = world
	var began := game
	if saved:
		game.people = saved.people
	game.begin(world, kind, players, options, saved)
	hud = Hud.new(began, world)
	root.add_child(hud)
	hud.leave.connect(leave)
	hud.rematch.connect(func():
		var l := _last
		_drop_table()
		start(l.kind, l.players, l.options))
	hud.open_settings.connect(func():
		game.paused = true
		var s := SettingsSheet.new()
		s.closed.connect(func(): if game: game.paused = false)
		root.add_child(s))
	hud.open_rules.connect(func():
		game.paused = true
		var s := Home.rules_sheet(game.kind)
		s.closed.connect(func(): if game: game.paused = false)
		root.add_child(s))


func _drop_table() -> void:
	if hud:
		hud.queue_free()
		hud = null
	if game:
		game.close()
		game = null


func leave() -> void:
	_drop_table()
	show_home()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		var now := Time.get_ticks_msec()
		if now - _backed < 250:
			return
		_backed = now
		var sheets := get_tree().get_nodes_in_group("sheets")
		if not sheets.is_empty():
			sheets[-1].back()
			return
		if hud:
			hud._open_menu()
		elif home:
			get_tree().quit()
