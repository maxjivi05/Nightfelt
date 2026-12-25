class_name Hud
extends Control

signal leave
signal open_settings
signal open_rules

var game: Match
var world: World
var plates: Array[Plate] = []
var _top: HBoxContainer
var _status: PanelContainer
var _status_row: HBoxContainer
var _actions: Container
var _panel: PanelContainer
var _corner: Container
var _bid := 0
var _margins := Vector4.ZERO
var _message: Label
var _was_portrait := false
var _chat: Button
var _link: Label
var _board: Sheet
var _next: Button
var _asked := false
var _goal := -1
var voice: Voice
var _mic: Button
var _sitting := {}
var _left := -1
var _shortcuts := {}

const TONES := [Color("d8a650"), Color("6f9ee8"), Color("79cfa0"), Color("e0828a"), Color("b492dd")]


func _init(m: Match, w: World) -> void:
	game = m
	world = w


func _ready() -> void:
	_was_portrait = world.portrait
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top = Kit.row(20)
	add_child(_top)
	var menu := Kit.icon_button("menu", tr("Menu"))
	menu.pressed.connect(_open_menu)
	_top.add_child(menu)
	_status = PanelContainer.new()
	_status.add_theme_stylebox_override("panel", Kit.box(Color(Kit.PANEL, 0.88), 54, Color(Kit.IVORY, 0.10), 2, Vector2(40, 14), 16))
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_row = Kit.row(18)
	_status_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_status_row.custom_minimum_size.y = 76
	_status_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.add_child(_status_row)
	add_child(_status)
	_corner = GridContainer.new()
	_corner.add_theme_constant_override("h_separation", 16)
	_corner.add_theme_constant_override("v_separation", 16)
	add_child(_corner)
	if game.net:
		_chat = Kit.icon_button("chat", tr("Chat"))
		_chat.pressed.connect(func():
			Kit.badge(_chat, 0)
			Kit.open(ChatSheet.new()))
		_shortcut(_chat, KEY_C)
		_corner.add_child(_chat)
	if game.net and not game.watching:
		var smile := Kit.icon_button("smile", tr("Reactions"))
		smile.pressed.connect(func(): Kit.open(ReactSheet.new()))
		_shortcut(smile, KEY_R)
		_corner.add_child(smile)
		_mic = Kit.icon_button("mic", tr("Voice chat"))
		_mic.pressed.connect(_toggle_mic)
		_shortcut(_mic, KEY_M)
		_corner.add_child(_mic)
	if not game.is_dice() and not game.watching:
		var sort := Kit.icon_button("sort", tr("Sort hand"))
		sort.pressed.connect(game.resort)
		_shortcut(sort, KEY_S)
		_corner.add_child(sort)
	if Config.get_value("play", "hints") and game.net == null:
		var h := Kit.icon_button("hint", tr("Hint"))
		h.pressed.connect(_hint)
		_shortcut(h, KEY_H)
		_corner.add_child(h)
	for s in game.seats:
		var p := Plate.new()
		p.seat = s
		p.who = game.people[s].name
		p.tone = TONES[s] if not Games.INFO[game.kind].teams else (TONES[0] if s % 2 == 0 else TONES[1])
		p.tapped.connect(_tap_plate.bind(s))
		add_child(p)
		plates.append(p)
	game.state_changed.connect(refresh)
	game.human_turn.connect(_on_turn)
	game.human_done.connect(_clear)
	game.said.connect(func(seat, text, tone): plates[seat].say(text, tone, _low(seat)))
	game.note.connect(Kit.toast)
	game.hand_finished.connect(_summary)
	game.selection_changed.connect(_offer)
	if game.net:
		_join_in()
	resized.connect(layout)
	world.framed.connect(layout)
	layout.call_deferred()
	if game.human:
		_on_turn.call_deferred()
	elif game.view.get("hand_over", false):
		_summary.call_deferred()


func _tap_plate(seat: int) -> void:
	var who = game.net.player(seat)
	if who:
		Kit.open(PersonSheet.new(who, voice, seat))
	else:
		SeatMap.ask(game.net.far(seat))


func _toggle_mic() -> void:
	if voice.on:
		voice.set_mic_muted(not voice.mic_muted)
	else:
		voice.mic_muted = false
		voice.set_on(true)


func _show_mic() -> void:
	var talking := voice.on and not voice.mic_muted
	_mic.icon = load("res://icons/%s.png" % ("mic_off" if voice.on and voice.mic_muted else "mic"))
	Kit.tint(_mic, Kit.BRASS if talking else Color(Kit.RAISED, 0.94), Kit.INK if talking else (Kit.WARN if voice.on else Kit.IVORY))


func _exit_tree() -> void:
	Sound.silence()
	if voice:
		voice.detach()


func _join_in() -> void:
	if not game.watching:
		_open_voice()
	game.net.changed.connect(_hush)
	game.net.seated.connect(_meet)
	game.net.linked.connect(_on_link)
	game.net.reacted.connect(func(seat, which):
		if seat >= 0:
			plates[seat].react(which, _low(seat)))
	game.net.chatted.connect(func(line):
		if get_tree().get_first_node_in_group("chat"):
			return
		Kit.badge(_chat, game.net.unread)
		if line.mine:
			return
		Sound.play("message")
		var text: String = line.text if line.text.length() < 30 else line.text.left(28).strip_edges() + "…"
		if line.seat >= 0:
			plates[line.seat].say(text, 0, _low(line.seat))
		else:
			Kit.toast("%s: %s" % [line.nick, text]))
	game.state_changed.connect(func():
		if _board and not game.view.hand_over:
			_board.close()
			_board = null)
	_meet()


func _open_voice() -> void:
	voice = Voice.new()
	add_child(voice)
	voice.attach(game.net)
	voice.seat = Match.ME
	voice.changed.connect(_show_mic)
	voice.refused.connect(Kit.toast)
	voice.talking.connect(func(seat, on):
		Sound.talking(seat, on)
		if seat >= 0 and seat < plates.size():
			plates[seat].talking = on)


func _low(seat: int) -> bool:
	return plates[seat].position.y < size.y * 0.45


func _on_link(on: bool) -> void:
	if _link:
		_link.queue_free()
		_link = null
	if on:
		return
	_link = Kit.pill(Kit.label(tr("Reconnecting"), 34, Kit.IVORY, false, 600))
	add_child(_link)
	_place_floating()


func _hush() -> void:
	if voice == null:
		return
	for p in plates:
		var who = game.net.player(p.seat)
		var id: String = who.id if who else ""
		if p.seat == Match.ME:
			continue
		if _sitting.get(p.seat, "") != id:
			_sitting[p.seat] = id
			voice.forget_player(p.seat)
		var quiet: bool = game.net.is_muted(id) or game.net.is_blocked(id)
		if quiet != voice.is_player_muted(p.seat):
			voice.set_player_muted(p.seat, quiet)


func _meet() -> void:
	game.meet()
	_hush()
	for p in plates:
		p.who = game.people[p.seat].name
		p.open = not game.mine(p.seat)
	refresh()
	if game.watching:
		_offer_seat()
		_update_board()
		return
	var goal: int = game.net.table.moves.get(game.net.me.id, -1)
	if goal != _goal:
		_goal = goal
		if goal >= 0:
			Kit.toast(tr("You'll take %s's seat after this hand") % game.net.sitter(goal))
	var me = game.net.player(Match.ME)
	if me and me.away and not _asked:
		_asked = true
		_clear()
		_show_actions([[tr("I'm back"), game.net.tell.bind({"t": "back"}), true]])
		_place_floating()
	elif _asked and me and not me.away:
		_asked = false
		_clear()
	_update_board()


func _seat_open() -> bool:
	var table: Dictionary = game.net.table
	return range(table.seats).any(func(s): return table.players[s] == null and game.net.promised(s) == "")


func _starts_again() -> bool:
	return game.view.match_over and (not game.watching or game.net.hosting())


func _offer_seat() -> void:
	var open := _seat_open()
	if open != (_actions != null):
		_show_actions([[tr("Take a seat"), func(): Kit.open(SeatSheet.new()), true]] if open else [])
	_place_floating()


func _update_board() -> void:
	if _next == null or not is_instance_valid(_next):
		return
	if game.watching and not _starts_again():
		_next.text = tr("Take a seat")
		_next.visible = _seat_open()
		return
	var over: bool = game.view.match_over
	var ready: bool = game.net.me.get("id", "") in game.net.table.get("ready", [])
	_next.disabled = ready or (over and not game.net.hosting())
	if over:
		_next.text = tr("Play again") if game.net.hosting() else tr("Waiting for %s") % game.net.host_name()
	else:
		var left := ceili(game.net.left())
		_next.text = tr("Waiting for the others") if ready else tr("Next hand")
		if left >= 0:
			_next.text += "  %d" % left


func _input(event: InputEvent) -> void:
	if _actions and event.is_action_pressed("ui_down") and not Desk.scope():
		var owner := get_viewport().gui_get_focus_owner()
		if owner and _actions.is_ancestor_of(owner):
			owner.release_focus()
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not get_tree().get_nodes_in_group("sheets").is_empty():
		return
	if event is InputEventKey and event.pressed and not event.echo and not event.ctrl_pressed and not event.alt_pressed and not event.meta_pressed:
		if _shortcuts.has(event.keycode) and is_instance_valid(_shortcuts[event.keycode]) and not _shortcuts[event.keycode].disabled:
			_shortcuts[event.keycode].pressed.emit()
			get_viewport().set_input_as_handled()
			return
	if _panel or game.paused:
		return
	if event.is_action_pressed("ui_left", true):
		game.step(-1)
	elif event.is_action_pressed("ui_right", true):
		game.step(1)
	elif event.is_action_pressed("ui_up") and _reach():
		_reach().grab_focus()
	elif event.is_action_pressed("ui_accept"):
		var enter: bool = event is InputEventKey and event.keycode in [KEY_ENTER, KEY_KP_ENTER]
		var main := _main_action()
		if main and (enter and game.limit() != 1 or game.cursor < 0 or game.is_dice() and enter):
			main.pressed.emit()
		else:
			game.press()
	else:
		return
	get_viewport().set_input_as_handled()


func _reach() -> Button:
	if _actions:
		for b in _actions.get_children():
			if not b.disabled:
				return b
	return null


func _main_action() -> Button:
	if _actions:
		for b in _actions.get_children():
			if b.has_meta("primary") and not b.disabled:
				return b
	return null


func _shortcut(b: Button, key: Key) -> void:
	_shortcuts[key] = b
	if OS.has_feature("pc"):
		b.tooltip_text = "%s (%s)" % [b.tooltip_text, OS.get_keycode_string(key)]


func _process(_delta: float) -> void:
	if game.net and _board and is_instance_valid(_board):
		_update_board()
	var left := ceili(game.left())
	for p in plates:
		p.left = left if p.active else -1
	if left != _left:
		_left = left
		if game.human and left > 0 and left <= 5:
			Sound.play("tick")


func layout() -> void:
	if not is_inside_tree():
		return
	var v := get_viewport_rect().size
	_margins = Kit.safe_margins(v)
	var l := _margins.x + 28
	var t := _margins.y + 24
	_top.position = Vector2(l, t)
	_corner.columns = 2 if world.portrait else 4
	_corner.reset_size()
	_corner.position = Vector2(v.x - _margins.z - 28 - _corner.size.x, t)
	game.set_area(Rect2(_margins.x, _margins.y, v.x - _margins.x - _margins.z, v.y - _margins.y - _margins.w))
	refresh()
	if world.portrait != _was_portrait:
		_was_portrait = world.portrait
		_offer()
	_place_floating()


func _place_floating() -> void:
	var v := get_viewport_rect().size
	_status.reset_size()
	_status.position = Vector2((v.x - _status.size.x) * 0.5, _margins.y + 24)
	if not world.portrait or _status.position.x < 160:
		_status.position = Vector2(_margins.x + 156, _margins.y + 24)
	if _link:
		_link.reset_size()
		_link.position = Vector2((v.x - _link.size.x) * 0.5, v.y * 0.30)
	for p in plates:
		p.brief = false
		p.room = 400.0 if world.portrait or v.x > 2000.0 else 170.0
		p.refresh()
		p.position = _plate_spot(p, v)
	for p in plates:
		if _crowding(p) > 0.0:
			p.brief = true
			p.refresh()
			p.position = _plate_spot(p, v)
			var over := _crowding(p)
			if over > 0.0:
				p.room = maxf(110.0, p.room_used() - over)
				p.refresh()
				p.position = _plate_spot(p, v)
	if _actions:
		_actions.reset_size()
		_actions.position = _action_spot(_actions.size, v)
	if _panel:
		_panel.reset_size()
		_panel.position = (v - _panel.size) * 0.5
	if _message:
		_message.reset_size()
		_message.position = _message_spot(v)


func _crowding(p: Plate) -> float:
	var mine := Rect2(p.position, p.size).grow(6)
	var others := plates.filter(func(q): return q != p).map(func(q): return Rect2(q.position, q.size))
	if game.is_melding():
		others.append(game.pile_rect())
	if game.mine(p.seat) and not world.portrait and not game.is_dice():
		others.append(game.hand_rect())
	var worst := 0.0
	for r in others:
		worst = maxf(worst, mine.intersection(r).size.x)
	return worst


func _hand_top(v: Vector2) -> float:
	if game.is_dice() or game.watching:
		return v.y - _margins.w - 190
	var n := maxi(game.hand(0).size(), 1)
	var m := game.hand_metrics(n)
	var h: float = m.height
	if world.portrait:
		return v.y - _margins.w - h * (1.10 if m.rows == 1 else 1.56) - 24
	return v.y - _margins.w - h * 0.94


func _action_spot(s: Vector2, v: Vector2) -> Vector2:
	if world.portrait or game.is_dice():
		return Vector2((v.x - s.x) * 0.5, _hand_top(v) - s.y - 34) if not (game.is_dice() or game.watching) else Vector2((v.x - s.x) * 0.5, v.y - _margins.w - s.y - 40)
	return Vector2(v.x - _margins.z - s.x - 34, v.y - _margins.w - s.y - 34)


func _message_spot(v: Vector2) -> Vector2:
	var y: float = (_actions.position.y if _actions and world.portrait else _hand_top(v)) - _message.size.y - 18
	if not world.portrait and not game.is_dice():
		y -= game.hand_metrics(maxi(game.hand(0).size(), 1)).height * 0.17
	if game.is_dice() and _actions:
		y = _actions.position.y - _message.size.y - 16
	return Vector2((v.x - _message.size.x) * 0.5, y)


func _tight(p: Plate, v: Vector2) -> bool:
	return world.portrait and v.y < v.x * 1.5 and world.camera.unproject_position(Vector3(0, 0, 0.44 - world.half.y)).y - 104 - p.size.y < _margins.y + 150


func _plate_spot(p: Plate, v: Vector2) -> Vector2:
	var pad := 24.0
	if game.mine(p.seat):
		if world.portrait:
			var low := _hand_top(v) - p.size.y - 14
			var y := _hand_top(v) - p.size.y - (184 if not game.is_dice() else 130)
			if _tight(p, v) and not game.is_dice():
				y = low
			return Vector2(_margins.x + pad, y)
		return Vector2(_margins.x + 34, v.y - _margins.w - p.size.y - 34)
	var side := game.seat_side(p.seat)
	var a := world.camera.unproject_position(game.seat_anchor(p.seat))
	var at: Vector2
	if absf(side.x) > 0.9 and side.y > -0.6 and game.seats != 3:
		at = Vector2(a.x - p.size.x * 0.5, a.y - (260.0 if world.portrait else 230.0) - p.size.y * 0.5)
		if _tight(p, v):
			at.y = maxf(at.y, _margins.y + (314 if game.seats == 5 else 252))
	elif world.portrait and _tight(p, v) and not game.is_dice() and game.seats != 3:
		at = Vector2(0.0 if side.x < 0.0 else v.x, _margins.y + 206) if game.seats == 5 else Vector2(a.x - 170 - p.size.x, _margins.y + 140)
	elif world.portrait:
		at = Vector2(a.x - p.size.x * 0.5, a.y - 104 - p.size.y if side.y < 0.5 else a.y + 104)
	elif game.is_dice():
		at = Vector2(a.x - p.size.x * 0.5, a.y - p.size.y * 0.5)
	elif game.seats == 5:
		at = Vector2(a.x - p.size.x * 0.5, a.y + 96)
	else:
		at = Vector2(a.x + (190.0 if side.x >= 0 else -190.0 - p.size.x), a.y - p.size.y * 0.5)
	return at.clamp(Vector2(_margins.x + pad, _margins.y + 150), Vector2(v.x - _margins.z - p.size.x - pad, v.y - 200))


func refresh() -> void:
	var view: Dictionary = game.view
	if view.is_empty():
		return
	var teams: bool = Games.INFO[game.kind].teams
	for p in plates:
		p.active = view.turn == p.seat and not view.hand_over
		p.dealer = view.dealer == p.seat and not game.is_dice()
		p.score = "" if teams else _number(view.scores[p.seat])
		p.detail = _detail(p.seat, view)
		p.short = _plural(game.held(p.seat), "card") if game.kind == "shanghai" and p.detail != tr("Away") else ""
		p.refresh()
	for c in _status_row.get_children():
		c.queue_free()
		_status_row.remove_child(c)
	if game.watching:
		_status_row.add_child(Kit.label(tr("Watching"), 30, Kit.MUTED))
		if teams:
			for s in 2:
				_status_row.add_child(Kit.label(_number(view.scores[s]), 44, TONES[s], false, 700))
		else:
			_status_row.add_child(Kit.label(_heading(view), 34, Kit.IVORY, false, 600))
	elif teams:
		_status_row.add_child(Kit.label(tr("You"), 30, Kit.MUTED))
		_status_row.add_child(Kit.label(_number(view.scores[0]), 44, Kit.BRASS, false, 700))
		_status_row.add_child(Kit.label(_number(view.scores[1]), 44, TONES[1], false, 700))
		_status_row.add_child(Kit.label(tr("Them"), 30, Kit.MUTED))
	else:
		_status_row.add_child(Kit.label(_heading(view), 34, Kit.IVORY, false, 600))
	if view.trump >= 0 and game.kind in ["blackbird", "euchre"]:
		var line := ColorRect.new()
		line.color = Color(Kit.IVORY, 0.18)
		line.custom_minimum_size = Vector2(2, 48)
		line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_status_row.add_child(line)
		_status_row.add_child(Kit.picture(Games.suit_icon(game.kind, view.trump), 46, Games.suit_color(game.kind, view.trump)))
		if game.kind == "blackbird" and view.contract > 0:
			_status_row.add_child(Kit.label(str(view.contract), 38, Kit.IVORY, false, 650))
	_place_floating()


func _heading(view: Dictionary) -> String:
	if game.is_dice():
		return tr("First to %s") % _number(view.contract)
	if game.kind == "shanghai":
		return tr("Deal %d: %s") % [view.hand_no, _contract(view.contract_text)]
	if game.kind == "hearts":
		return tr("Hand %d") % view.hand_no
	return tr("Hand %d, to %d") % [view.hand_no, int(game.options.get("target", 100))]


func _contract(text: String) -> String:
	return text.replace(", ", " + ")


func _detail(seat: int, view: Dictionary) -> String:
	if game.net:
		var p = game.net.player(seat)
		if p and (p.away or not p.here):
			return tr("Away")
	match game.kind:
		"blackbird":
			if view.phase == "bid":
				return str(view.bids[seat]) if view.bids[seat] > 0 else ""
			if view.contract_player == seat:
				return tr("Bid %d") % view.contract
			return ""
		"spades":
			if view.bids[seat] < 0:
				return ""
			return tr("%d of %s") % [view.tricks[seat], tr("nil") if view.bids[seat] == 0 else str(view.bids[seat])]
		"hearts":
			return ""
		"euchre":
			if view.trump < 0:
				return ""
			var made: String = tr("Maker, ") if view.contract_player == seat else ""
			return made + _plural(view.tricks[seat], "trick") if made != "" or view.tricks[seat] > 0 else ""
		"shanghai":
			return "%s, %s" % [_plural(game.held(seat), "card"), _plural(view.buys_left[seat], "buy")] if not view.buys_left.is_empty() else ""
		"rummy":
			return _plural(game.held(seat), "card")
	return ""


static func _plural(n: int, word: String) -> String:
	return TranslationServer.translate_plural("%d " + word, "%d " + word + "s", n) % n


static func _number(n: int) -> String:
	var s := str(absi(n))
	if s.length() > 3:
		s = s.insert(s.length() - 3, ",")
	return ("−" if n < 0 else "") + s


func _say(text: String) -> void:
	if _message:
		_message.queue_free()
		_message = null
	if text == "":
		return
	_message = Kit.pill(Kit.label(text, 34, Kit.IVORY, false, 550))
	add_child(_message)


func _clear() -> void:
	if _actions:
		_actions.queue_free()
		_actions = null
	if _panel:
		_panel.queue_free()
		_panel = null
	_say("")


func _show_actions(list: Array) -> void:
	if _actions:
		_actions.queue_free()
		_actions = null
	if list.is_empty():
		return
	var tall := not world.portrait and list.size() > 1 and not game.is_dice()
	_actions = Kit.column(16) if tall else Kit.row(20)
	for a in list:
		var b := Kit.button(a[0], a[2] if a.size() > 2 else false)
		b.disabled = a.size() > 3 and a[3]
		b.pressed.connect(a[1])
		_actions.add_child(b)
	add_child(_actions)


func _on_turn() -> void:
	_clear()
	Sound.play("turn")
	Sound.buzz(18)
	refresh()
	_offer()


func _move(type: String, a := 0, cards := PackedInt32Array()) -> void:
	game.submit({"type": type, "a": a, "cards": cards})


func _offer() -> void:
	if not game.human:
		return
	var view := game.view
	var chosen := PackedInt32Array(game.selected)
	match view.phase:
		"bid":
			_bid_panel()
		"nest":
			_say(tr("Put five cards back"))
			_show_actions([[tr("Put back %d of 5") % chosen.size(), _move.bind("discard", 0, chosen), true, not game.engine.is_legal({"type": "discard", "cards": chosen})]])
		"name":
			_suit_panel(tr("Name the trump color"), [0, 1, 2, 3])
		"give":
			var way: String = {1: tr("left"), 2: tr("right"), 3: tr("across")}.get((int(view.hand_no) - 1) % 4 + 1, "")
			_say(tr("Pass three cards %s") % way)
			_show_actions([[tr("Pass %d of 3") % chosen.size(), _move.bind("give", 0, chosen), true, chosen.size() != 3]])
		"order1":
			var up := Games.suit(game.kind, view.up_card)
			_say(tr("%s for trump?") % Games.suit_name(game.kind, up))
			_show_actions([[tr("Pass"), _move.bind("pass")], [tr("Order it up") if view.dealer != 0 else tr("Pick it up"), _move.bind("order", 0), true], [tr("Alone"), _move.bind("order", 1)]])
		"order2":
			var open := []
			for s in 4:
				if game.engine.is_legal({"type": "name_suit", "a": s}):
					open.append(s)
			_suit_panel(tr("Name trump"), open, true)
		"dealer_discard":
			_say(tr("Discard one card"))
			_show_actions([[tr("Discard"), _move.bind("discard", 0, chosen), true, chosen.size() != 1]])
		"draw":
			_say(tr("Draw a card"))
			_show_actions([[tr("Stock"), _move.bind("draw_stock"), true], [tr("Discard pile"), _move.bind("draw_discard"), false, not game.engine.is_legal({"type": "draw_discard"})]])
		"buy":
			_say(tr("Buy this card?"))
			_show_actions([[tr("No thanks"), _move.bind("decline")], [tr("Buy"), _move.bind("buy"), true]])
		"play":
			if game.is_melding():
				_meld_actions(chosen)
			elif chosen.size() == 1:
				_say("")
				_show_actions([[tr("Play"), _move.bind("play", 0, chosen), true]])
			else:
				_say(tr("Your turn"))
				_show_actions([])
		"roll":
			_say(tr("Your turn"))
			_show_actions([[tr("Roll"), _move.bind("roll"), true]])
		"keep", "choose":
			var ready := game.dice_ready()
			_say(tr("%s this turn") % _number(view.turn_points) if ready else tr("Tap the dice you want to keep"))
			var bank := {"type": "bank"}
			_show_actions([[tr("Bank %s") % _number(view.turn_points) if ready else tr("Bank"), _move.bind("bank"), false, not (ready and game.engine.is_legal(bank))],
				[tr("Roll again"), _move.bind("roll"), true, not ready]])
	_place_floating()


func _meld_actions(chosen: PackedInt32Array) -> void:
	var meld := {"type": "meld", "cards": chosen}
	var list := []
	if chosen.is_empty():
		_say(tr("Meld, or discard to end your turn"))
	else:
		_say("")
	var can: bool = chosen.size() >= 3 and game.engine.is_legal(meld)
	if can:
		list.append([tr("Lay down"), _move.bind("meld", 0, chosen), true])
	if chosen.size() == 1:
		var target := game.lay_off_target(chosen[0])
		if target >= 0:
			list.append([tr("Add to meld"), _move.bind("lay_off", target, chosen), true])
		list.append([tr("Discard"), _move.bind("discard", 0, chosen), target < 0, not game.engine.is_legal({"type": "discard", "cards": chosen})])
	elif not chosen.is_empty() and not can:
		list.append([tr("Clear"), game.clear_selection])
	_show_actions(list)


func _bid_panel() -> void:
	if _panel:
		_panel.queue_free()
	_panel = Kit.panel()
	var c := Kit.column(28)
	_panel.add_child(c)
	var title := Kit.label(tr("Your bid"), 54, Kit.IVORY, true, 600)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.add_child(title)
	if game.peeking:
		var info := Kit.paragraph(tr("You're far enough behind to bid nil without looking."), 34)
		info.custom_minimum_size.x = 620
		info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		c.add_child(info)
		var r := Kit.row()
		r.alignment = BoxContainer.ALIGNMENT_CENTER
		c.add_child(r)
		var peek := Kit.button(tr("See my cards"), true)
		peek.pressed.connect(func():
			game.look()
			_offer())
		var blind := Kit.button(tr("Blind nil"))
		blind.pressed.connect(func():
			game.look()
			_move("blind_nil"))
		r.add_child(blind)
		r.add_child(peek)
	elif game.kind == "spades":
		var grid := GridContainer.new()
		grid.columns = 7
		grid.add_theme_constant_override("h_separation", 12)
		grid.add_theme_constant_override("v_separation", 12)
		for n in 14:
			var b := Kit.button(tr("Nil") if n == 0 else str(n), false, 38)
			b.custom_minimum_size = Vector2(112, 104)
			b.pressed.connect(_move.bind("bid", n))
			if n == 3:
				b.set_meta("primary", true)
			grid.add_child(b)
		c.add_child(grid)
		if game.view.bids[2] >= 0:
			var p := Kit.label(tr("%s bid %s") % [game.people[2].name, tr("nil") if game.view.bids[2] == 0 else str(game.view.bids[2])], 34, Kit.MUTED)
			p.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			c.add_child(p)
	else:
		var low := 0
		var high := 0
		for v in range(5, 205, 5):
			if game.engine.is_legal({"type": "bid", "a": v / 5}):
				if low == 0:
					low = v
				high = v
		_bid = low
		var r := Kit.row(24)
		r.alignment = BoxContainer.ALIGNMENT_CENTER
		var number := Kit.label(str(_bid), 120, Kit.BRASS, true, 600)
		number.custom_minimum_size.x = 250
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var less := Kit.button("−", false, 60)
		var more := Kit.button("+", false, 60)
		var place := Kit.button(tr("Bid %d") % _bid, true)
		place.custom_minimum_size.x = 260
		var update := func(step: int):
			_bid = clampi(_bid + step, low, high)
			number.text = str(_bid)
			place.text = tr("Bid %d") % _bid
			less.disabled = _bid <= low
			more.disabled = _bid >= high
		less.pressed.connect(func(): update.call(-5))
		more.pressed.connect(func(): update.call(5))
		less.disabled = true
		more.disabled = low >= high
		r.add_child(less)
		r.add_child(number)
		r.add_child(more)
		c.add_child(r)
		var s := Kit.row(24)
		s.alignment = BoxContainer.ALIGNMENT_CENTER
		if game.engine.is_legal({"type": "pass"}):
			var pass_button := Kit.button(tr("Pass"))
			pass_button.custom_minimum_size.x = 260
			pass_button.pressed.connect(_move.bind("pass"))
			s.add_child(pass_button)
		place.pressed.connect(func(): _move("bid", _bid / 5))
		s.add_child(place)
		c.add_child(s)
	_pop(_panel)


func _suit_panel(title: String, open: Array, euchre := false) -> void:
	if _panel:
		_panel.queue_free()
	_panel = Kit.panel()
	var c := Kit.column(30)
	_panel.add_child(c)
	var t := Kit.label(title, 50, Kit.IVORY, true, 600)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.add_child(t)
	var alone := [false]
	var r := Kit.row(20)
	r.alignment = BoxContainer.ALIGNMENT_CENTER
	for s in open:
		var b := Kit.icon_button("menu", Games.suit_name(game.kind, s), 160)
		b.icon = Games.suit_icon(game.kind, s)
		for k in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
			b.add_theme_color_override(k, Games.suit_color(game.kind, s))
		b.add_theme_constant_override("icon_max_width", 90)
		b.pressed.connect(func(): _move("name_suit", s + (16 if alone[0] else 0)))
		r.add_child(b)
	c.add_child(r)
	if euchre:
		var e := Kit.row(20)
		e.alignment = BoxContainer.ALIGNMENT_CENTER
		e.add_child(Kit.segments([[tr("With partner"), 0], [tr("Alone"), 1]], 0, func(v): alone[0] = v == 1))
		if game.engine.is_legal({"type": "pass"}):
			var b := Kit.button(tr("Pass"))
			b.pressed.connect(_move.bind("pass"))
			e.add_child(b)
		c.add_child(e)
	_pop(_panel)


func _pop(p: Control) -> void:
	p.add_to_group("choices")
	add_child(p)
	p.reset_size()
	p.position = (get_viewport_rect().size - p.size) * 0.5
	p.pivot_offset = p.size * 0.5
	p.scale = Vector2.ONE * 0.94
	p.modulate.a = 0.0
	var t := p.create_tween().set_parallel()
	t.tween_property(p, "scale", Vector2.ONE, 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(p, "modulate:a", 1.0, 0.14)


func _hint() -> void:
	if not game.human:
		return
	Kit.toast(tr("Thinking it through"))
	var move := await game.hint()
	if move.is_empty():
		return
	var text := ""
	match move.type:
		"bid":
			text = tr("Try %s") % (tr("nil") if game.kind == "spades" and move.a == 0 else str(move.a * (5 if game.kind == "blackbird" else 1)))
		"pass":
			text = tr("I'd pass")
		"order":
			text = tr("Order it up") + (tr(", alone") if move.a else "")
		"name_suit":
			text = tr("Try %s") % Games.suit_name(game.kind, move.a & 15).to_lower()
		"draw_stock":
			text = tr("Draw from the stock")
		"draw_discard":
			text = tr("Take the discard")
		"buy":
			text = tr("Worth buying")
		"decline":
			text = tr("Let it go")
		"bank":
			text = tr("Bank it")
		"roll":
			text = tr("Roll")
		"meld":
			text = tr("Lay these down")
		"lay_off":
			text = tr("Add this to a meld")
		"discard":
			text = tr("Discard this") if move.cards.size() == 1 else tr("Put these back")
		"give":
			text = tr("Pass these")
		"play":
			text = tr("Play this one")
		"keep":
			text = tr("Keep these")
	Kit.toast(text)


func _open_menu() -> void:
	game.paused = true
	var sheet := Sheet.new(tr("Paused") if game.net == null else Games.title(game.kind), 720)
	add_child(sheet)
	var c := sheet.body
	if voice and voice.on:
		var hush := Kit.button(tr("Turn off voice chat"))
		hush.pressed.connect(func():
			sheet.close()
			voice.set_on(false))
		c.add_child(hush)
	var items := [[tr("Resume"), true, func(): sheet.close()], [tr("How to play"), false, func():
			sheet.close()
			open_rules.emit()], [tr("Settings"), false, func():
			sheet.close()
			open_settings.emit()], [tr("Leave the table"), false, func():
			sheet.close()
			leave.emit()]]
	if game.net:
		items.insert(1, [tr("Seats"), false, func():
			sheet.close()
			Kit.open(SeatSheet.new())])
	for item in items:
		var b := Kit.button(item[0], item[1])
		b.pressed.connect(item[2])
		c.add_child(b)
	sheet.closed.connect(func(): game.paused = false)


func _summary() -> void:
	var view := game.view
	var over: bool = view.match_over
	var teams: bool = Games.INFO[game.kind].teams
	var won: bool = over and 0 in view.winners and not game.watching
	await get_tree().create_timer(0.5).timeout
	if not is_inside_tree() or (game.net and not game.view.hand_over):
		return
	if _board and is_instance_valid(_board):
		_board.close()
	if over and game.witnessed:
		Sound.play("match_won" if won else "match_lost")
		if not game.watching:
			_record(won)
	elif not over:
		Sound.play("hand_won" if _took_hand(view.hand_scores) else "hand_lost")
	var heading := tr("You win") if won else (tr("%s wins") % (_side(1 if 0 not in view.winners else 0) if teams else game.people[view.winners[0]].name) if over and not view.winners.is_empty() else (tr("Hand %d") % view.hand_no))
	var sheet := Sheet.new(heading, 860, false)
	if won:
		sheet.crown()
	add_child(sheet)
	_board = sheet
	var c := sheet.body
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 40)
	grid.add_theme_constant_override("v_separation", 22)
	for t in ["", tr("This hand"), tr("Total")] if not game.is_dice() else ["", "", tr("Total")]:
		var l := Kit.label(t, 30, Kit.MUTED)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(l)
	var rows := [0, 1] if teams else range(game.seats)
	for s in rows:
		var name: String = game.people[s].name
		if teams:
			name = tr("You and %s") % game.people[2].name if game.mine(s) else _pair(s)
		var who := Kit.label(name, 38, Kit.IVORY if s == 0 else Kit.MUTED.lightened(0.3), false, 650 if s == 0 else 500)
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		who.clip_text = true
		grid.add_child(who)
		var delta: int = view.hand_scores[s] if not game.is_dice() and s < view.hand_scores.size() else 0
		var d := Kit.label("" if game.is_dice() else (("+" if delta > 0 else "") + _number(delta)), 38, Kit.WARN if delta < 0 else Kit.IVORY)
		d.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(d)
		var total := Kit.label(_number(view.scores[s]), 46, Kit.BRASS, false, 700)
		total.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(total)
	c.add_child(grid)
	var note := _result_note(view)
	if note != "":
		c.add_child(Kit.paragraph(note, 34))
	var r := Kit.row(20)
	sheet.footer.add_child(r)
	var go := Kit.button(tr("Play again") if over else tr("Next hand"), true)
	go.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var out := Kit.button(tr("Leave"))
	r.add_child(out)
	r.add_child(go)
	out.pressed.connect(func(): leave.emit())
	if game.net:
		_next = go
		_update_board()
		out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		go.pressed.connect(func():
			if game.watching and not _starts_again():
				Kit.open(SeatSheet.new())
				return
			go.disabled = true
			if over:
				game.net.tell({"t": "start"})
			else:
				game.proceed())
		return
	go.pressed.connect(func():
		sheet.close()
		if over:
			rematch.emit()
		else:
			game.proceed())


signal rematch


func _pair(side: int) -> String:
	return tr("%s and %s") % [game.people[side].name, game.people[side + 2].name]


func _side(side: int) -> String:
	return _pair(side) if game.watching else tr("The other side")


func _took_hand(points: Array) -> bool:
	if points.is_empty():
		return true
	return points[0] <= points.min() if game.kind in ["hearts", "shanghai"] else points[0] >= points.max()


func _result_note(view: Dictionary) -> String:
	if game.watching and game.kind == "spades":
		return ""
	match game.kind:
		"blackbird":
			var side: int = view.contract_player % 2
			var who: String = _pair(side) if game.watching else (tr("You") if side == 0 else tr("They"))
			return (tr("%s made the bid of %d") if view.hand_scores[side] > 0 else tr("%s missed the bid of %d")) % [who, view.contract]
		"spades":
			return tr("Bags: %d for you, %d for them") % [view.bags[0], view.bags[1]] if int(game.options.get("bags", 1)) else ""
	return ""


func _record(won: bool) -> void:
	if game.autoplay:
		return
	var s: Dictionary = Config.data.stats.get(game.kind, {"played": 0, "won": 0, "streak": 0, "best": 0})
	s.played += 1
	s.won += 1 if won else 0
	s.streak = s.streak + 1 if won else 0
	s.best = maxi(s.best, s.streak)
	Config.data.stats[game.kind] = s
	Config.save()
