class_name Home
extends Control

signal chosen(kind: String, players: int, options: Dictionary)
signal resumed
signal open_settings

var world: World
var _cards: Array[Card3D] = []
var _at := 0.0
var _goal := 0.0
var _drag_from := -1.0
var _start := 0.0
var _moved := false
var _panel: VBoxContainer
var _title: Label
var _line: Label
var _play: Button
var _resume: Button
var _corner: HBoxContainer
var _brand: Label
var _friends: Button
var _clock := 0.0
var _leaving := false


func _init(w: World) -> void:
	world = w


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS
	for i in Games.ORDER.size():
		var c := Card3D.new()
		world.add_child(c)
		c.setup(1000 + i, Games.COVER_LAYER[Games.ORDER[i]], 0, world.cover_material)
		c.deck = 1
		c.set_held(true)
		_cards.append(c)
	_goal = float(Config.data.play.get("last", 0))
	_at = _goal + 2.5
	_brand = Kit.label("Nightfelt", 76, Kit.IVORY, true, 560)
	add_child(_brand)
	_corner = Kit.row(18)
	if Online.available():
		_friends = Kit.icon_button("people", tr("Friends"))
		_friends.pressed.connect(func(): Kit.open(FriendsSheet.new()))
		_corner.add_child(_friends)
		Online.changed.connect(_count)
		_count()
	for item in [["chart", tr("Record"), _stats], ["book", tr("How to play"), _rules], ["gear", tr("Settings"), func(): open_settings.emit()]]:
		var b := Kit.icon_button(item[0], item[1])
		b.pressed.connect(item[2])
		_corner.add_child(b)
	add_child(_corner)
	_panel = Kit.column(22)
	add_child(_panel)
	_line = Kit.label("", 38, Kit.IVORY.darkened(0.08))
	_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_line.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_line.add_theme_constant_override("shadow_outline_size", 10)
	_panel.add_child(_line)
	var r := Kit.row(20)
	r.alignment = BoxContainer.ALIGNMENT_CENTER
	_panel.add_child(r)
	_resume = Kit.button(tr("Resume"))
	_resume.pressed.connect(func(): vanish(func(): resumed.emit()))
	r.add_child(_resume)
	_play = Kit.button(tr("Play"), true)
	_play.custom_minimum_size.x = 380
	_play.pressed.connect(_setup)
	r.add_child(_play)
	var saved = Config.load_match()
	_resume.visible = saved is Dictionary and saved.has("engine")
	if _resume.visible:
		_resume.text = tr("Resume %s") % Games.title(saved.engine.kind)
	resized.connect(_layout)
	_layout.call_deferred()
	_name()


func _count() -> void:
	Kit.badge(_friends, Online.asks.size() + Online.invites.size())


func _layout() -> void:
	var v := get_viewport_rect().size
	var m := Kit.safe_margins(v)
	_brand.position = Vector2(m.x + 40, m.y + 26)
	_corner.reset_size()
	_corner.position = Vector2(v.x - m.z - 32 - _corner.size.x, m.y + 28)
	var w := minf(v.x - 80, 900)
	_panel.custom_minimum_size.x = w
	_panel.reset_size()
	_panel.position = Vector2((v.x - w) * 0.5, v.y - m.w - _panel.size.y - (150 if v.y > v.x else 34))


func _current() -> int:
	return clampi(roundi(_goal), 0, Games.ORDER.size() - 1)


func _name() -> void:
	_line.text = tr(Games.INFO[Games.ORDER[_current()]].line)


func _process(delta: float) -> void:
	_clock += delta
	if _leaving:
		return
	_at = lerpf(_at, _goal, 1.0 - exp(-delta * 9.0))
	var v := get_viewport_rect().size
	var tall := v.y > v.x
	var width := v.x * 0.60 if tall else v.y * 0.40
	var center := Vector2(v.x * 0.5, v.y * (0.45 if tall else 0.445))
	if tall:
		var top := _corner.position.y + _corner.size.y
		var room := _panel.position.y - top
		width = minf(width, room * 0.90 * Card3D.SIZE.x / Card3D.SIZE.y)
		center.y = minf(center.y, top + room * 0.5)
	for i in _cards.size():
		var d := i - _at
		var near := clampf(1.0 - absf(d), 0.0, 1.0)
		near = near * near * (3.0 - 2.0 * near)
		var w := width * lerpf(0.72, 1.0, near)
		var x := center.x + signf(d) * (pow(absf(d), 0.86)) * width * (0.92 if tall else 1.02)
		var bob := sin(_clock * 1.1 + i) * 5.0 * near
		var t := world.hold_transform(Vector2(x, center.y + absf(d) * 14.0 + bob), w, clampf(d, -3, 3) * 0.035, near * 30.0)
		var turn := clampf(-d, -1.0, 1.0) * 0.55 + sin(_clock * 0.7) * 0.05 * near
		t.basis = world.camera.global_transform.basis * Basis(Vector3.UP, turn) * Basis(Vector3.RIGHT, PI * 0.5 + cos(_clock * 0.9) * 0.025 * near) * Basis(Vector3.UP, -clampf(d, -3, 3) * 0.035)
		_cards[i].transform = t
		_cards[i].set_dim(0.85 * (1.0 - near))
		_cards[i].visible = absf(d) < 3.6


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_drag_from = event.position.x
			_start = _goal
			_moved = false
		elif _drag_from >= 0:
			var v := get_viewport_rect().size
			if not _moved:
				var step := v.x * (0.28 if v.y > v.x else 0.12)
				var off: float = event.position.x - v.x * 0.5
				if absf(off) > step:
					_goal = clampf(roundf(_goal) + signf(off), 0, Games.ORDER.size() - 1)
					Sound.play("slide", 0.6)
				elif event.position.y > v.y * 0.15 and event.position.y < v.y * 0.75:
					_setup()
			else:
				_goal = clampf(roundf(_goal), 0, Games.ORDER.size() - 1)
			_drag_from = -1.0
			_name()
	elif event is InputEventMouseMotion and _drag_from >= 0:
		var d: float = event.position.x - _drag_from
		if absf(d) > 18:
			_moved = true
		if _moved:
			var before := _current()
			_goal = clampf(_start - d / (get_viewport_rect().size.x * 0.5), -0.3, Games.ORDER.size() - 0.7)
			if _current() != before:
				Sound.play("slide", 0.5)
				Sound.buzz(6)
				_name()
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		step_by(1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_left"):
		step_by(-1)
	elif event.is_action_pressed("ui_right"):
		step_by(1)


func step_by(n: int) -> void:
	_goal = clampf(roundf(_goal) + n, 0, Games.ORDER.size() - 1)
	Sound.play("slide", 0.6)
	_name()


func _setup() -> void:
	var kind: String = Games.ORDER[_current()]
	Config.data.play.last = _current()
	var info: Dictionary = Games.INFO[kind]
	var sheet := Sheet.new(tr(info.title), 900)
	add_child(sheet)
	var saved: Dictionary = Config.data.games.get(kind, {})
	var players := [int(saved.get("players", info.players[-1] if info.players.size() < 3 else info.players[1]))]
	var options := Games.defaults(kind)
	options.merge(saved.get("options", {}), true)
	var add := func(title: String, values: Array, current, pick: Callable):
		var c := Kit.column(14)
		c.add_child(Kit.label(title, 34, Kit.IVORY, false, 600))
		c.add_child(Kit.segments(values, current, pick))
		sheet.body.add_child(c)
	if info.players.size() > 1:
		var counts := []
		for n in info.players:
			counts.append([str(n), n])
		add.call(tr("Players"), counts, players[0], func(v): players[0] = v)
	var levels := []
	for i in 4:
		levels.append([tr(Games.LEVELS[i]), i])
	add.call(tr("Opponents"), levels, Config.get_value("play", "level"), func(v): Config.put("play", "level", v))
	for o in info.options:
		add.call(tr(o.label), o.values, options[o.key], func(v): options[o.key] = v)
	var go := Kit.button(tr("Deal") if kind != "ten_thousand" else tr("Start"), true)
	var keep := func():
		for k in options:
			options[k] = int(options[k])
		Config.data.games[kind] = {"players": players[0], "options": options}
		Config.save()
	go.pressed.connect(func():
		keep.call()
		sheet.close()
		vanish(func(): chosen.emit(kind, players[0], options)))
	sheet.footer.add_child(go)
	if Online.available():
		var together := Kit.button(tr("Play with friends"))
		together.pressed.connect(func():
			keep.call()
			sheet.close()
			Kit.open(RoomSheet.new(kind, players[0], options)))
		sheet.footer.add_child(together)


func _rules() -> void:
	add_child(rules_sheet(Games.ORDER[_current()]))


static func rules_sheet(kind: String) -> Sheet:
	var sheet := Sheet.new(TranslationServer.translate(Games.INFO[kind].title), 960)
	for part in Games.INFO[kind].rules:
		var c := Kit.column(10)
		c.add_child(Kit.label(TranslationServer.translate(part[0]), 40, Kit.BRASS, false, 650))
		c.add_child(Kit.paragraph(TranslationServer.translate(part[1]), 36, Kit.IVORY.darkened(0.12)))
		sheet.body.add_child(c)
	return sheet


func _stats() -> void:
	var sheet := Sheet.new(tr("Record"), 900)
	add_child(sheet)
	var any := false
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 44)
	grid.add_theme_constant_override("v_separation", 24)
	for t in ["", tr("Played"), tr("Won"), tr("Best run")]:
		var l := Kit.label(t, 30, Kit.MUTED)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(l)
	for kind in Games.ORDER:
		var s: Dictionary = Config.data.stats.get(kind, {})
		if s.is_empty():
			continue
		any = true
		var n := Kit.label(tr(Games.title(kind)), 38, Kit.IVORY, false, 600)
		n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(n)
		for v in [str(int(s.played)), str(int(s.won)), str(int(s.best))]:
			var l := Kit.label(v, 40, Kit.BRASS, false, 650)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			grid.add_child(l)
	if any:
		sheet.body.add_child(grid)
	else:
		sheet.body.add_child(Kit.paragraph(tr("Finish a game and your results will show up here."), 36))


func vanish(then: Callable) -> void:
	if _leaving:
		return
	_leaving = true
	Sound.play("shuffle", 0.5)
	var t := create_tween()
	t.tween_property(self, "modulate:a", 0.0, 0.2)
	for i in _cards.size():
		var c := _cards[i]
		var target := world.camera.global_transform * Vector3((i - _at) * 2.2, 6.0, -9.0)
		c.create_tween().tween_property(c, "position", target, 0.45).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN).set_delay(absf(i - _at) * 0.04)
	await get_tree().create_timer(0.55).timeout
	for c in _cards:
		c.queue_free()
	then.call()
	queue_free()
