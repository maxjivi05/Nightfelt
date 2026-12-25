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
var lobby: LobbySheet
var _opening := false
var _talk := {}


func _ready() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
		if a.begins_with("set:"):
			Config.persist = false
			Config.data.graphics[kv[0].substr(4)] = float(kv[1])
	_scale_ui()
	VoiceCodec.use_voice_session(false)
	world = World.new()
	add_child(world)
	layer = CanvasLayer.new()
	add_child(layer)
	root = Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_to_group("stage")
	layer.add_child(root)
	var top := Control.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_to_group("top")
	layer.add_child(top)
	fps = Kit.label("", 28, Kit.MUTED)
	fps.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	fps.grow_horizontal = Control.GROW_DIRECTION_BOTH
	fps.grow_vertical = Control.GROW_DIRECTION_BEGIN
	Kit.pill(fps)
	layer.add_child(fps)
	get_viewport().size_changed.connect(_resize)
	Desk.framed.connect(_scale_ui)
	_resize()
	Online.seated.connect(_on_seated)
	Online.moved.connect(_on_moved)
	Online.denied.connect(func(why): Kit.toast(Online.explain(why)))
	Online.fed.connect(_on_fed)
	Online.refused.connect(_on_refused)
	Online.invited.connect(_on_invited)
	Online.called.connect(_on_called)
	if args.has("out") or args.has("tour") or args.has("soak") or args.has("online") or args.has("seats") or args.has("voice") or args.has("idle") or args.has("deal"):
		Config.persist = false
		var d: Node = load("res://dev/director.gd").new()
		d.set("main", self)
		d.set("args", args)
		add_child(d)
		return
	show_home()
	if Online.last_room() != "":
		var room := Online.last_room()
		_offer(tr("Your table is still open"), tr("Rejoin"), func(): Online.join(room), Online.leave_last)


func _scale_ui() -> void:
	var dpi := DisplayServer.screen_get_dpi()
	if dpi <= 0:
		return
	var short := minf(DisplayServer.window_get_size().x, DisplayServer.window_get_size().y) / dpi
	if OS.has_feature("mobile"):
		get_window().content_scale_factor = clampf(2.9 / maxf(short, 0.1), 0.62, 1.0)
	elif Desk.windowed():
		get_window().content_scale_factor = clampf(6.0 / maxf(short, 0.1), 0.76, 1.0)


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


func start(kind: String, players: int, options: Dictionary, saved = null, auto := false, net: Node = null) -> void:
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
	game.begin(world, kind, players, options, saved, net)
	hud = Hud.new(began, world)
	root.add_child(hud)
	hud.leave.connect(leave)
	if hud.voice and _talk.get("on", false):
		hud.voice.mic_muted = _talk.muted
		hud.voice.set_on(true)
	_talk = {}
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
	if game and game.net:
		game.net.leave()
	_drop_table()
	show_home()


func _clear_sheets() -> void:
	for s in get_tree().get_nodes_in_group("sheets"):
		s.close()


func _online_game() -> bool:
	return game != null and game.net != null


func _on_seated() -> void:
	if Online.table.stage != "lobby" or _online_game() or is_instance_valid(lobby):
		return
	_clear_sheets()
	if game:
		_drop_table()
		show_home()
	lobby = LobbySheet.new()
	root.add_child(lobby)


func _on_moved() -> void:
	if not _online_game():
		return
	if hud and hud.voice:
		_talk = {"on": hud.voice.on, "muted": hud.voice.mic_muted}
	_clear_sheets()
	_drop_table()


func _on_fed() -> void:
	if _online_game() or _opening:
		return
	_opening = true
	_clear_sheets()
	lobby = null
	var open := func():
		_opening = false
		if not Online.at_table() or Online.feed.is_empty():
			show_home()
			return
		var t := Online.table
		start(t.kind, t.seats, t.options, null, false, Online)
	if game:
		_drop_table()
		open.call()
	elif is_instance_valid(home):
		home.vanish(open)
	else:
		open.call()


func _on_refused(why: String) -> void:
	Kit.toast(Online.explain(why))
	if is_instance_valid(lobby):
		lobby.close()
		lobby = null
	if _online_game():
		_clear_sheets()
		_drop_table()
		show_home()


func _on_invited(invite: Dictionary) -> void:
	if Online.code == invite.room:
		return
	_offer(tr("%s invites you to %s") % [invite.from.nick, tr(Games.title(invite.kind))], tr("Join"), _accept.bind(invite.room), Online.dismiss.bind(invite.room))


func _on_called(room: String, invite: Dictionary) -> void:
	if Online.code == room:
		return
	if invite.is_empty():
		_offer(tr("Join table %s?") % room, tr("Join"), _accept.bind(room), func(): pass)
	elif game or Online.at_table():
		_on_invited(invite)
	else:
		_accept(room)


func _accept(room: String) -> void:
	for b in get_tree().get_nodes_in_group("banner"):
		b.queue_free()
	Online.dismiss(room)
	if _online_game():
		_drop_table()
		show_home()
	if is_instance_valid(lobby):
		lobby.close()
		lobby = null
	Online.join(room)


func _offer(title: String, action: String, yes: Callable, no: Callable) -> void:
	for b in get_tree().get_nodes_in_group("banner"):
		b.queue_free()
	get_tree().get_first_node_in_group("top").add_child(Banner.new(title, action, yes, no))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		var owner := get_viewport().gui_get_focus_owner()
		if hud or not get_tree().get_nodes_in_group("sheets").is_empty():
			_back()
		elif owner:
			owner.release_focus()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_back()


func _back() -> void:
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
