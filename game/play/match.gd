class_name Match
extends Node

signal state_changed
signal human_turn
signal human_done
signal said(seat: int, text: String, tone: int)
signal note(text: String)
signal hand_finished
signal selection_changed

const ME := 0
const BLANK := 1000
const BACKLOG := 30

var world: World
var engine: CardEngine
var kind := ""
var seats := 4
var options := {}
var people: Array = []
var view := {}
var human := false
var paused := false:
	set(value):
		paused = value and net == null
var net: Node
var witnessed := true
var watching := false
var autoplay := false
var speed := 1.0
var level := 2
var selected: Array[int] = []
var cards := {}
var dice: Array[Dice3D] = []
var peeking := false
var mismatches := 0
var hint_card := []
var cursor := -1
var _perch := 0

var _hands: Array = []
var _trick: Array = []
var _discards: Array = []
var _melds: Array = []
var _nest: Array = []
var _stock := 0
var _up := -1
var _stock_nodes: Array[Card3D] = []
var _alive := true
var _ui := Rect2()
var _press := Vector2.ZERO
var _pressed_card := -1
var _dragging := false
var _drag_order := -1
var _rng := RandomNumberGenerator.new()
var _dice_spots: Array = []
var _hinting := false
var _following := false
var _rush := false
var _outbox: Array = []
var _kept := {}
var _dealing := false
var _hurry := false
var _packs: Array = []
var _deck: Array[Card3D] = []
var _kitty := 0
var _central := false
var _clock := 0.0
var _lapsing := false


func begin(w: World, game: String, players: int, opts: Dictionary, saved = null, room: Node = null) -> void:
	world = w
	net = room
	kind = game
	seats = players
	options = opts
	engine = CardEngine.new()
	level = int(Config.get_value("play", "level"))
	speed = [0.65, 1.0, 1.7][int(Config.get_value("play", "speed"))]
	world.deck_material = world.bird_material if kind == "blackbird" else world.card_material
	_rng.randomize()
	watching = net != null and net.watching()
	people = [{"name": net.seat_name(ME) if watching else tr("You"), "bold": 0.0}]
	if net:
		for s in range(1, seats):
			people.append({"name": net.seat_name(s)})
	elif saved:
		people = saved.people
		seats = int(saved.engine.players)
		options = saved.engine.options
	else:
		var pool := Games.PEOPLE.duplicate()
		pool.shuffle()
		for i in seats - 1:
			people.append({"name": pool[i][0], "bold": pool[i][1]})
	if net:
		engine.setup(kind, seats, options)
		net.fed.connect(_run)
	elif saved and engine.load_state(saved.engine):
		_teach()
		_adopt()
		peeking = _may_go_blind() and not saved.get("looked", true)
		place(0.0)
	else:
		engine.setup(kind, seats, options)
		_teach()
		engine.start(randi() if not autoplay else 7)
	Config.changed.connect(_on_config)
	_run()


func _teach() -> void:
	for s in seats:
		var known := Config.profile(kind, "you" if s == ME else people[s].name)
		if known.is_empty():
			known = {"aggression": people[s].bold}
		engine.set_profile(s, known)


func remember() -> void:
	if autoplay or net:
		return
	for s in seats:
		Config.store_profile(kind, "you" if s == ME else people[s].name, engine.get_profile(s))
	Config.save_profiles()


func store() -> void:
	if autoplay or net:
		return
	if view.get("match_over", false):
		Config.save_match(null)
	else:
		Config.save_match({"engine": engine.save_state(), "people": people, "looked": not peeking})


func mine(seat: int) -> bool:
	return seat == ME and not watching


func meet() -> void:
	for s in range(0 if watching else 1, seats):
		people[s].name = net.seat_name(s)


func close() -> void:
	_alive = false
	for id in cards:
		cards[id].queue_free()
	for c in _stock_nodes:
		c.queue_free()
	for d in dice:
		d.queue_free()
	cards.clear()
	queue_free()


func _on_config(section: String) -> void:
	if section == "play":
		level = int(Config.get_value("play", "level"))
		speed = [0.65, 1.0, 1.7][int(Config.get_value("play", "speed"))]
		_clock = float(Config.get_value("play", "clock"))
	elif section == "table":
		for id in cards:
			cards[id].set_back(int(Config.get_value("table", "back")))
		for c in _stock_nodes:
			c.set_back(int(Config.get_value("table", "back")))
	elif section == "hands" and not _hands.is_empty() and not _dealing and not _dragging:
		_hands[ME] = order_hand(_hands[ME])
		place(0.3)


func set_area(ui: Rect2) -> void:
	var moved := ui != _ui
	_ui = ui
	if _dealing:
		if moved:
			_regroup()
	elif not _hands.is_empty() or not dice.is_empty():
		place(0.0)


func is_dice() -> bool:
	return kind == "ten_thousand"


func is_melding() -> bool:
	return kind == "rummy" or kind == "shanghai"


func held(seat: int) -> int:
	return _packs[seat].size() if _dealing and seat < _packs.size() else hand(seat).size()


func hand(seat: int) -> Array:
	return _hands[seat] if seat < _hands.size() else []


func _tempo() -> float:
	var rate := speed
	if net:
		rate *= 1.0 + 0.15 * maxi(0, net.feed.size() - 4)
	return rate * 3.5 if _hurry else rate


func _pitch() -> float:
	return clampf(sqrt(_tempo()), 0.9, 1.3)


func _travel(card: Card3D) -> float:
	return clampf(0.55 + card.position.distance_to(card.home.origin) * 0.16, 0.6, 1.15)


func _wait(seconds: float) -> void:
	var left := seconds
	while left > 0.0 and _alive and not _rush:
		await get_tree().process_frame
		if not paused:
			left -= get_process_delta_time() * _tempo()


func _each(count: int, pace: float, act: Callable) -> void:
	var clock := 0.0
	var k := 0
	while k < count and _alive:
		while k < count and (k * pace <= clock or _rush):
			act.call(k)
			k += 1
		if k < count:
			await get_tree().process_frame
			if not paused:
				clock += minf(get_process_delta_time(), 0.05) * _tempo()


func _show(events: Array) -> void:
	view = engine.view()
	await _animate(events)
	if not _alive:
		return
	_adopt(true)
	state_changed.emit()


func _settle() -> bool:
	if engine.hand_over():
		remember()
		store()
		hand_finished.emit()
		return true
	if not mine(engine.turn()) or autoplay:
		return false
	human = true
	_clock = float(Config.get_value("play", "clock"))
	selected.clear()
	_refresh_legal()
	store()
	human_turn.emit()
	return true


func _run() -> void:
	if net:
		_follow()
		return
	while _alive:
		await _show(engine.take_events())
		if not _alive or _settle():
			return
		var began := Time.get_ticks_msec()
		engine.think(level)
		while _alive and engine.thinking():
			await get_tree().process_frame
		if not _alive:
			return
		var spent := (Time.get_ticks_msec() - began) / 1000.0
		await _wait(maxf(0.0, (0.45 if not is_dice() else 0.7) - spent * speed))
		if not _alive:
			return
		var move := engine.thought()
		if not engine.play(move):
			push_error("engine refused its own move %s" % move)
			return


func _follow() -> void:
	if _following:
		_rush = not net.feed.is_empty() and not net.feed[0].has("events")
		return
	_following = true
	while _alive and not net.feed.is_empty():
		if human:
			_stand_down()
			place(0.2, hand(ME))
		if net.feed.size() > BACKLOG:
			net.feed = [net.feed[-1]]
			net.feed[0].erase("events")
		var item: Dictionary = net.feed.pop_front()
		_rush = false
		witnessed = item.has("events")
		if witnessed and int(view.get("turn", -1)) >= 0 and not mine(int(view.turn)):
			await _wait(0.3)
			if not _alive:
				return
		_kept = {}
		if not engine.load_seat(Marshalls.base64_to_raw(item.state), net.home()):
			push_error("table state refused")
			continue
		if witnessed:
			await _show(engine.read_events(item.events))
			continue
		_outbox.clear()
		for s in range(0 if watching else 1, _hands.size()):
			_hands[s] = _hands[s].filter(func(id): return id >= BLANK)
		_adopt()
		place(0.25)
		state_changed.emit()
	_following = false
	if _alive and not _send_next():
		_settle()


func caught_up() -> bool:
	return not _following and net.feed.is_empty() and _outbox.is_empty() and not engine.hand_over()


func _send_next() -> bool:
	if _outbox.is_empty() or engine.hand_over() or engine.turn() != ME:
		_outbox.clear()
		return false
	net.move(_outbox.pop_front())
	return true


func left() -> float:
	if net:
		return minf(net.left(), float(net.table.get("limit", 60))) if caught_up() else -1.0
	return maxf(_clock, 0.0) if human and int(Config.get_value("play", "clock")) > 0 else -1.0


func _process(delta: float) -> void:
	if net or not human or paused or not _alive or int(Config.get_value("play", "clock")) <= 0:
		return
	_clock -= minf(delta, 0.25)
	if _clock <= 0.0 and not _lapsing:
		_lapse()


func _lapse() -> void:
	_lapsing = true
	peeking = false
	_stand_down()
	place(0.2, hand(ME))
	while _alive and engine.thinking():
		await get_tree().process_frame
	if _alive:
		engine.think(level)
	while _alive and engine.thinking():
		await get_tree().process_frame
	_lapsing = false
	if not _alive:
		return
	var move := engine.thought()
	if move.type == "blind_nil":
		move = {"type": "bid", "a": 3}
	engine.play(move)
	_run()


func _stand_down() -> void:
	cursor = -1
	human = false
	hint_card = []
	selected.clear()
	_pressed_card = -1
	_dragging = false
	human_done.emit()
	_clear_marks()


func submit(move: Dictionary) -> bool:
	if not human or not engine.is_legal(move):
		return false
	if net:
		_outbox = [move] if _kept.is_empty() or move.type == "keep" else [_kept, move]
		_send_next()
	else:
		engine.play(move)
		store()
	_stand_down()
	if not net:
		_run()
	return true


func proceed() -> void:
	if net:
		net.tell({"t": "next"})
		return
	if engine.match_over() or not engine.hand_over():
		return
	engine.next_hand()
	_run()


func hint() -> Dictionary:
	if not human or _hinting or net:
		return {}
	_hinting = true
	engine.think(3)
	while _alive and engine.thinking():
		await get_tree().process_frame
	_hinting = false
	if not _alive or not human:
		return {}
	var move := engine.thought()
	hint_card = Array(move.cards)
	_refresh_legal()
	return move


func _node(id: int) -> Card3D:
	if not cards.has(id):
		var c := Card3D.new()
		world.add_child(c)
		c.setup(id, Games.layer(kind, id) if id < BLANK else 0, int(Config.get_value("table", "back")), world.deck_material)
		c.deck = 0
		c.transform = _deck_spot(0)
		cards[id] = c
	return cards[id]


func _face_down(b: Basis) -> Basis:
	return b * Basis(Vector3.BACK, PI)


func _deck_spot(order: int) -> Transform3D:
	var at := Vector3(0, 0.01 + order * 0.0055, -0.1)
	var piled := is_melding() and not _central
	if piled:
		at += _pile_center() + Vector3(-0.52 * _pile_scale(), 0, 0)
		at.z += 0.1
	return Transform3D(_face_down(Basis.IDENTITY).scaled(Vector3.ONE * (_pile_scale() if piled else 1.1)), at)


func _pack_spot(seat: int, index: int) -> Transform3D:
	var out := seat_side(seat).normalized()
	var at := seat_anchor(seat) - Vector3(out.x, 0, out.y) * 0.12
	var lean := sin(index * 2.4 + seat) * 0.05
	at += Vector3(sin(index * 1.7) * 0.012, 0.01 + index * 0.0055, cos(index * 2.9) * 0.012)
	return Transform3D(_face_down(Basis(Vector3.UP, seat_turn(seat) + lean)).scaled(Vector3.ONE * (0.95 if mine(seat) else 0.74)), at)


func _pile_center() -> Vector3:
	return Vector3(0, 0, -world.half.y * (0.50 if world.portrait else 0.42)) if is_melding() else Vector3.ZERO


func hand_rect() -> Rect2:
	var count := hand(ME).size()
	if count == 0 or watching:
		return Rect2()
	var m := hand_metrics(count)
	var wide: float = m.width * 1.04 + m.step * (mini(m.per_row, count) - 1)
	return Rect2(_ui.get_center().x - wide * 0.5, _ui.end.y - m.height, wide, m.height)


func pile_rect() -> Rect2:
	var c := _pile_center()
	var reach := Vector2(0.52 + Card3D.SIZE.x * 0.5, Card3D.SIZE.y * 0.5) * _pile_scale()
	var a := world.camera.unproject_position(c - Vector3(reach.x, 0, reach.y))
	var b := world.camera.unproject_position(c + Vector3(reach.x, 0, reach.y))
	return Rect2(a, Vector2.ZERO).expand(b)


func _pile_scale() -> float:
	return 1.05 if world.portrait else 1.0


func seat_side(seat: int) -> Vector2:
	return side_of(seat, seats)


static func side_of(seat: int, count: int) -> Vector2:
	match count:
		2:
			return [Vector2(0, 1), Vector2(0, -1)][seat]
		3:
			return [Vector2(0, 1), Vector2(-1, -0.52), Vector2(1, -0.52)][seat]
		4:
			return [Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1), Vector2(1, 0)][seat]
	return [Vector2(0, 1), Vector2(-1, 0.18), Vector2(-0.55, -1), Vector2(0.55, -1), Vector2(1, 0.18)][seat]


func seat_anchor(seat: int) -> Vector3:
	var side := seat_side(seat)
	var inset := Vector2(0.40, 0.44)
	return Vector3(side.x * (world.half.x - inset.x), 0, side.y * (world.half.y - inset.y))


func seat_turn(seat: int) -> float:
	var side := seat_side(seat)
	if absf(side.x) > 0.9:
		return PI * 0.5 if side.x < 0 else -PI * 0.5
	return 0.0


func _rival_spot(seat: int, index: int, count: int) -> Transform3D:
	var a := seat_anchor(seat)
	var turn := seat_turn(seat)
	var scale := 0.74 if seats < 5 else 0.62
	var room := 1.9 if absf(turn) < 0.1 else (2.2 if world.portrait else 1.9)
	var step := minf(0.19, room / maxf(count, 1))
	var u := index - (count - 1) * 0.5
	var along := Vector3(cos(turn), 0, -sin(turn))
	var out := Vector3(seat_side(seat).x if absf(turn) > 0.1 else 0.0, 0, seat_side(seat).y if absf(turn) < 0.1 else 0.0).normalized()
	var sag := u * u * step * step * 0.16
	var fan := -u * step * 0.32 * (1.0 if out.z < 0.0 or absf(turn) > 0.1 else -1.0)
	var at := a + along * u * step + out * sag + Vector3.UP * (0.012 + index * 0.0055)
	return Transform3D(_face_down(Basis(Vector3.UP, turn - fan)).scaled(Vector3.ONE * scale), at)


func _trick_spot(seat: int, order: int, id: int) -> Transform3D:
	var side := seat_side(seat)
	var k := 1.42 if world.portrait else 1.32
	var jitter := fmod(id * 0.37, 1.0) - 0.5
	var at := Vector3(side.x * 0.62 * k * 0.72, 0.012 + order * 0.008, side.y * 0.62 * k * 0.73 - 0.05)
	return Transform3D(Basis(Vector3.UP, jitter * 0.22 - side.x * 0.06).scaled(Vector3.ONE * k), at)


func _nest_spot(index: int, count: int) -> Transform3D:
	var at := Vector3((index - (count - 1) * 0.5) * 0.2, 0.01 + index * 0.006, 0)
	return Transform3D(_face_down(Basis(Vector3.UP, (index - (count - 1) * 0.5) * -0.05)).scaled(Vector3.ONE * 0.95), at)


func hand_metrics(count: int) -> Dictionary:
	var v := _ui.size
	if v.x <= 0:
		v = get_viewport().get_visible_rect().size
		_ui = Rect2(Vector2.ZERO, v)
	var tall := world.portrait
	var rows := 2 if tall and count > 11 else 1
	var width := (236.0 if rows == 1 else 206.0) if tall else 196.0
	var room := v.x - 70.0 if tall else maxf(v.x - 790.0, v.x * 0.62)
	var per_row := ceili(count / float(rows))
	if per_row < 5:
		width *= 1.12
	var step := minf(width * 0.66, (room - width) / maxf(per_row - 1, 1))
	return {"rows": rows, "width": width, "step": step, "per_row": per_row, "height": width * Card3D.SIZE.y / Card3D.SIZE.x}


func _hand_spot(index: int, count: int, raise: float) -> Dictionary:
	var m := hand_metrics(count)
	var row: int = index / m.per_row
	var column: int = index % m.per_row
	var in_row: int = mini(m.per_row, count - row * m.per_row)
	var u := column - (in_row - 1) * 0.5
	var base: float = _ui.end.y - (m.height * 0.60 if world.portrait else m.height * 0.44)
	if m.rows == 2:
		base -= (1 - row) * m.height * 0.46
	var bow: float = pow(u / maxf(in_row, 6.0) * 2.0, 2.0) * 26.0
	var tilt: float = u / maxf(in_row, 6.0) * 0.20
	var at := Vector2(_ui.get_center().x + u * m.step, base + bow - m.height * raise)
	return {"at": at, "width": m.width, "tilt": tilt, "order": index}


func _meld_layout() -> Array:
	var out := []
	var width := world.half.x * 2.0 - (0.9 if world.portrait else 2.6)
	var top := -world.half.y * (0.24 if world.portrait else 0.12)
	var bottom := world.half.y * (0.60 if world.portrait else 0.42)
	var scale := 0.92
	while scale > 0.3:
		out.clear()
		var x := 0.0
		var z := top
		var line := []
		var fits := true
		for m in _melds:
			var n: int = m.cards.size()
			var span := (Card3D.SIZE.x + (n - 1) * 0.27) * scale
			if x > 0.0 and x + span > width:
				_center_line(line, x, width, scale)
				x = 0.0
				z += Card3D.SIZE.y * scale * 1.1
				line = []
			var item := {"x": x, "z": z, "scale": scale, "count": n, "shift": 0.0}
			line.append(item)
			out.append(item)
			x += span + 0.16 * scale
		_center_line(line, x, width, scale)
		if z + Card3D.SIZE.y * scale * 0.5 > bottom and not _melds.is_empty():
			fits = false
		if fits:
			break
		scale *= 0.92
	return out


func _center_line(line: Array, used: float, width: float, scale: float) -> void:
	for item in line:
		item.shift = (width - used + 0.16 * scale) * 0.5 - width * 0.5


func _meld_spot(layout: Dictionary, index: int) -> Transform3D:
	var s: float = layout.scale
	var x: float = layout.x + layout.shift + (Card3D.SIZE.x * 0.5 + index * 0.27) * s
	return Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * s), Vector3(x, 0.012 + index * 0.006, layout.z))


func _discard_spot(index: int, count: int) -> Transform3D:
	var from_top := count - 1 - index
	var id: int = _discards[index]
	var jitter := (fmod(id * 0.37, 1.0) - 0.5) * 0.16
	var at := _pile_center() + Vector3(0.52 * _pile_scale(), 0.01 + minf(index, 40) * 0.0055, 0)
	if from_top > 0:
		jitter *= 1.6
	return Transform3D(Basis(Vector3.UP, jitter).scaled(Vector3.ONE * _pile_scale()), at)


func order_hand(ids: Array) -> Array:
	return ids if watching else Games.arrange(kind, ids, view.get("trump", -1), Config.hand_order(kind))


func resort() -> void:
	var want := Config.hand_order(kind)
	Config.put_hand(kind, "by", "suit" if want.by == "rank" else "rank")


func place(time := 0.34, only: Array = [], lift := 0.0, stagger := 0.0) -> void:
	if is_dice():
		_place_dice(time)
		return
	if _dealing:
		return
	var n := 0
	for seat in _hands.size():
		var ids: Array = _hands[seat]
		for i in ids.size():
			var id: int = ids[i]
			if not only.is_empty() and id not in only:
				continue
			var c := _node(id)
			c.visible = true
			if mine(seat):
				var metric := hand_metrics(ids.size())
				var last: bool = i == ids.size() - 1 or i % int(metric.per_row) == int(metric.per_row) - 1
				c.set_cover(9.0 if last or ids[i] in selected and ids[i + 1] not in selected or _dragging and ids[i + 1] == _pressed_card else (metric.step / metric.width - 0.5) * Card3D.SIZE.x)
				if id == _pressed_card and _dragging:
					continue
				var s := _hand_spot(i, ids.size(), (0.15 if id in selected else 0.0) + ((0.1 if Desk.keys else 0.06) if id == cursor else 0.0))
				if _is_blind():
					c.set_held(true)
					var t := world.hold_transform(s.at, s.width, s.tilt, s.order)
					t.basis = _face_down(t.basis)
					c.glide(t, time, n * stagger, lift)
				else:
					var was := c.in_hand
					c.set_held(true)
					c.glide(world.hold_transform(s.at, s.width, s.tilt, s.order), time, n * stagger, 0.0 if was else lift)
			else:
				c.set_held(false)
				c.glide(_rival_spot(seat, i, ids.size()), time, n * stagger, lift)
			n += 1
	for i in _trick.size():
		var id: int = _trick[i].card
		if only.is_empty() or id in only:
			_drop(id, _trick_spot(_trick[i].player, i, id), time, lift)
	for i in _nest.size():
		if only.is_empty() or _nest[i] in only:
			_drop(_nest[i], _nest_spot(i, _nest.size()), time, lift)
	if _up >= 0 and (only.is_empty() or _up in only):
		_drop(_up, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 1.3), Vector3(0.0, 0.05, 0.05)), time, lift)
	var layout := _meld_layout()
	for m in _melds.size():
		for i in _melds[m].cards.size():
			var id: int = _melds[m].cards[i]
			if only.is_empty() or id in only:
				_drop(id, _meld_spot(layout[m], i), time, lift)
	for i in _discards.size():
		if only.is_empty() or _discards[i] in only:
			_drop(_discards[i], _discard_spot(i, _discards.size()), time, lift)
			_node(_discards[i]).visible = i >= _discards.size() - 6
	_place_stock()


func _drop(id: int, at: Transform3D, time: float, lift: float) -> void:
	var c := _node(id)
	c.visible = true
	c.set_held(false)
	c.set_dim(0.0)
	c.set_glow(Color.TRANSPARENT)
	c.glide(at, time, 0.0, lift)


func _place_stock() -> void:
	var want := 0
	if is_melding():
		want = clampi(ceili(_stock / 4.0), 0 if _stock == 0 else 1, 18)
	elif kind == "euchre":
		want = _kitty
	while _stock_nodes.size() < want:
		var c := Card3D.new()
		world.add_child(c)
		c.setup(-1, 0, int(Config.get_value("table", "back")), world.deck_material)
		_stock_nodes.append(c)
	for i in _stock_nodes.size():
		_stock_nodes[i].visible = i < want
		var t := _deck_spot(i)
		t.basis = t.basis * Basis(Vector3.UP, sin(i * 2.4) * 0.012)
		_stock_nodes[i].stop()
		_stock_nodes[i].transform = t


func _may_go_blind() -> bool:
	return kind == "spades" and not autoplay and int(options.get("blind_nil", 1)) == 1 and view.phase == "bid" and view.bids[ME] < 0 and view.scores[1] - view.scores[0] >= 100


func _is_blind() -> bool:
	return peeking


func look() -> void:
	peeking = false
	store()
	place(0.4)


func _blanks(count: int, besides: Array = []) -> Array:
	var out := []
	var id := BLANK
	while out.size() < count:
		if not _held_anywhere(id) and id not in _nest and id not in besides:
			var c := _node(id)
			if not c.visible:
				c.stop()
				c.transform = _deck_spot(18)
			out.append(id)
		id += 1
	return out


func _veil() -> void:
	var used := []
	for s in range(0 if watching else 1, view.hands.size()):
		var known := hand(s).slice(0, view.hands[s].size())
		known.append_array(_blanks(view.hands[s].size() - known.size(), used))
		used.append_array(known)
		view.hands[s] = known
	if kind == "blackbird" and view.phase == "bid":
		view.nest = _nest.duplicate() if _nest.size() == view.nest.size() else _blanks(view.nest.size(), used)


func _uncover(blank: int, id: int) -> void:
	var from := _node(blank)
	var to := _node(id)
	from.stop()
	from.visible = false
	to.stop()
	to.set_held(false)
	to.transform = from.transform
	to.visible = true


func _pick(seat: int, id: int, taken: Array) -> int:
	var held: Array = _hands[seat]
	if id in held:
		return id
	var free := held.filter(func(c): return c >= BLANK and c not in taken)
	if free.is_empty():
		free = held.filter(func(c): return c not in taken)
	if free.is_empty():
		return id if id >= 0 else _blanks(1, taken)[0]
	var from: int = free[_rng.randi_range(0, free.size() - 1)]
	if id < 0:
		return from
	held[held.find(from)] = id
	_uncover(from, id)
	return id


func _faces(e: Dictionary) -> Array:
	var ids := Array(e.cards)
	if net == null:
		return ids
	var p: int = e.player
	if e.type == "take_nest" and kind == "blackbird":
		if not mine(p):
			return _nest.duplicate()
		for i in mini(ids.size(), _nest.size()):
			_uncover(_nest[i], ids[i])
	if mine(p):
		return ids
	match e.type:
		"deal", "draw_stock":
			return _blanks(ids.size())
		"buy":
			return ids.slice(0, 1) + _blanks(ids.size() - 1)
		"give", "discard", "play", "meld", "lay_off":
			for i in ids.size():
				ids[i] = _pick(p, ids[i], ids)
	return ids


func _adopt(check := false) -> void:
	view = engine.view()
	if net and not is_dice():
		_veil()
	if is_dice():
		_adopt_dice()
		return
	var fresh: Array = view.hands
	if check and not _same(fresh):
		mismatches += 1
		push_warning("table out of step with engine in %s" % view.phase)
	var next := []
	for seat in fresh.size():
		var keep := []
		var truth := Array(fresh[seat])
		if seat < _hands.size():
			for id in _hands[seat]:
				if id in truth:
					keep.append(id)
		for id in truth:
			if id not in keep:
				keep.append(id)
		next.append(order_hand(keep) if seat == ME and keep.size() != (_hands[seat].size() if seat < _hands.size() else -1) and not is_melding() else keep)
	var changed := not check
	if check and not _same(fresh):
		changed = true
	_hands = next
	if changed:
		if not check:
			_hands[ME] = order_hand(_hands[ME])
		_trick = view.trick.duplicate()
		_discards = Array(view.discards)
		_melds = view.melds.duplicate(true)
		_nest = Array(view.nest) if kind == "blackbird" and view.phase == "bid" else []
		_up = view.up_card
		_kitty = 3 if kind == "euchre" and _up >= 0 else 0
	_stock = view.stock
	if changed:
		var live := {}
		for h in _hands:
			for id in h:
				live[id] = true
		for t in _trick:
			live[t.card] = true
		for group in [_discards, _nest, [_up]]:
			for id in group:
				live[id] = true
		for m in _melds:
			for id in m.cards:
				live[id] = true
		for id in cards:
			if not live.has(id):
				cards[id].visible = false
		place(0.25)
	else:
		_place_stock()


func _same(fresh: Array) -> bool:
	if fresh.size() != _hands.size():
		return false
	for seat in fresh.size():
		var a := Array(fresh[seat])
		var b: Array = _hands[seat].duplicate()
		a.sort()
		b.sort()
		if a != b:
			return false
	if is_melding():
		if Array(view.discards) != _discards or view.melds.size() != _melds.size():
			return false
		for i in _melds.size():
			var a := Array(view.melds[i].cards)
			var b: Array = Array(_melds[i].cards).duplicate()
			a.sort()
			b.sort()
			if a != b:
				return false
	return true


func _animate(events: Array) -> void:
	var i := 0
	while i < events.size() and _alive:
		var e: Dictionary = events[i]
		e.last = i == events.size() - 1 or events[i + 1].type != e.type
		if e.type == "deal":
			var deals := []
			while i < events.size() and events[i].type == "deal":
				deals.append(events[i])
				i += 1
			await _deal(deals)
			continue
		if is_dice():
			await _dice_event(e)
		else:
			await _event(e)
		i += 1


func _bare(c: Card3D) -> void:
	c.set_held(false)
	c.set_dim(0.0)
	c.set_glow(Color.TRANSPARENT)


func _split(order: Array[Card3D]) -> Array:
	var left: Array[Card3D] = []
	var right: Array[Card3D] = []
	var half := order.size() / 2
	var sides := []
	for c in order:
		var to_left := _rng.randi_range(0, 1) == 0
		if not sides.is_empty() and sides[-1] == to_left and _rng.randf() < 0.6:
			to_left = not to_left
		if left.size() >= half:
			to_left = false
		elif right.size() >= order.size() - half:
			to_left = true
		(left if to_left else right).append(c)
		sides.append(to_left)
	return [left, right, sides]


func _shuffled(from: Transform3D, aside: float, lean: float, height: float) -> Transform3D:
	var size := from.basis.get_scale().x
	return Transform3D(Basis(Vector3.UP, lean) * from.basis, from.origin + Vector3(aside * size, height, 0))


func _riffle(order: Array[Card3D], cut: Array, last: bool) -> void:
	var count := order.size()
	var rise := count * 0.0028 + 0.05
	for side in 2:
		var pack: Array[Card3D] = cut[side]
		var way := -1.0 if side == 0 else 1.0
		for i in pack.size():
			pack[i].glide(_shuffled(_deck_spot(i), way * 0.46, way * -0.13, rise), 0.24 / _tempo(), 0.0, 0.1)
	await _wait(0.26)
	if not _alive:
		return
	Sound.play("riffle", 1.0, order[0].position, _pitch())
	await _each(count, 0.46 / count, func(i: int):
		var way := -1.0 if cut[2][i] else 1.0
		order[i].glide(_shuffled(_deck_spot(i), way * 0.2, way * -0.09, 0.0), 0.13 / _tempo(), 0.0, 0.03))
	await _wait(0.16)
	if not _alive:
		return
	for i in count:
		order[i].glide(_deck_spot(i), 0.18 / _tempo())
	Sound.play("bridge", 0.9, order[0].position, _pitch())
	await _wait(0.22)
	if last and _alive:
		Sound.play("square", 0.9, order[0].position)


func _shuffle(order: Array[Card3D], gather: bool) -> void:
	var second := _split(order)
	var between: Array[Card3D] = []
	between.append_array(second[0])
	between.append_array(second[1])
	var first := _split(between)
	var start: Array[Card3D] = []
	start.append_array(first[0])
	start.append_array(first[1])
	if gather:
		Sound.play("gather", 1.0, _deck_spot(0).origin)
		for i in start.size():
			start[i].glide(_deck_spot(i), 0.42 / _tempo(), 0.12 * i / start.size() / _tempo(), 0.12)
		await _wait(0.6)
	if _alive:
		await _riffle(between, first, false)
	if _alive:
		await _riffle(order, second, true)


func _regroup() -> void:
	for i in _deck.size():
		_deck[i].glide(_deck_spot(i), 0.2)
	for s in _packs.size():
		for i in _packs[s].size():
			_packs[s][i].glide(_pack_spot(s, i), 0.2)


func _deal(deals: Array) -> void:
	_dealing = true
	_central = true
	_hurry = false
	var again := not cards.is_empty()
	_hands = []
	_packs = []
	_deck = []
	for s in seats:
		_hands.append([])
		_packs.append([])
	var most := 0
	var total := 0
	for d in deals:
		_hands[d.player] = _faces(d)
		most = maxi(most, d.cards.size())
		total += d.cards.size()
	if kind == "blackbird":
		_nest = Array(view.nest) if net == null else _blanks(view.nest.size())
	_kitty = 3 if kind == "euchre" else 0
	_stock = view.stock
	_place_stock()
	var turns := []
	for k in most:
		for d in deals:
			if k < d.cards.size():
				turns.append([d.player, _hands[d.player][k]])
	for c in _stock_nodes:
		if c.visible:
			_deck.append(c)
	for id in _nest:
		_deck.append(_node(id))
	for i in range(turns.size() - 1, -1, -1):
		_deck.append(_node(turns[i][1]))
	var side := seat_anchor(maxi(int(view.dealer), 0)) * 1.7
	var spare: Array[Card3D] = []
	for id in cards:
		var c: Card3D = cards[id]
		c.stop()
		_bare(c)
		if c in _deck:
			if not again:
				c.transform = _deck_spot(_deck.find(c)).translated(side)
			c.visible = true
		elif c.visible:
			spare.append(c)
			c.glide(_deck_spot(0), 0.4 / _tempo(), 0.0, 0.1)
	for c in _stock_nodes:
		if c.visible and not again:
			c.transform = c.transform.translated(side)
	for i in 2:
		await get_tree().process_frame
	if not _alive:
		return
	await _shuffle(_deck, true)
	if not _alive:
		return
	for c in spare:
		c.visible = false
	await _wait(0.12)
	var pace := clampf(3.0 / maxf(total, 1.0), 0.032, 0.11)
	await _each(turns.size(), pace, func(k: int):
		var seat: int = turns[k][0]
		var c := _node(turns[k][1])
		_deck.erase(c)
		_packs[seat].append(c)
		c.glide(_pack_spot(seat, _packs[seat].size() - 1), 0.32 / _tempo(), 0.0, 0.16, 0.7)
		if pace > 0.05 or k % 2 == 0:
			Sound.play("deal", _travel(c), c.home.origin)
		if is_melding() and _packs[seat].size() == 1 + k / deals.size() and k % deals.size() == deals.size() - 1:
			state_changed.emit())
	await _wait(0.42)
	if not _alive:
		return
	peeking = _may_go_blind()
	_hands[ME] = order_hand(_hands[ME])
	var stock := _deck.map(func(c): return c.transform)
	_dealing = false
	_central = false
	_packs = []
	_deck = []
	Sound.play("fan", 1.0, _pack_spot(ME, 0).origin)
	for s in seats:
		if not _hands[s].is_empty():
			place(0.42 / _tempo(), _hands[s], 0.22, (0.024 if s == ME else 0.012) / _tempo())
	if not _nest.is_empty():
		place(0.35 / _tempo(), _nest, 0.12)
	if is_melding():
		for i in stock.size():
			var to := _stock_nodes[i].transform
			_stock_nodes[i].transform = stock[i]
			_stock_nodes[i].glide(to, 0.4 / _tempo(), 0.0, 0.05)
	await _wait(0.46 + 0.024 * _hands[ME].size())
	_hurry = false


func _reveal(id: int) -> void:
	var i: int = _hands[ME].find(id)
	if i > 0:
		_node(_hands[ME][i - 1]).set_cover(9.0)


func _give_up(seat: int, id: int) -> void:
	if mine(seat):
		_reveal(id)
	_hands[seat].erase(id)


func _restock() -> void:
	var under := _discards.slice(0, -1)
	_dealing = true
	Sound.play("gather", 1.0, _pile_center())
	for i in under.size():
		var c := _node(under[i])
		c.visible = i >= under.size() - 24
		c.glide(_deck_spot(i % 24), 0.4 / _tempo(), 0.0, 0.2)
	await _wait(0.44)
	if not _alive:
		return
	for id in under:
		cards[id].visible = false
	_discards = _discards.slice(-1)
	_stock = view.stock
	_place_stock()
	var pile: Array[Card3D] = []
	for c in _stock_nodes:
		if c.visible:
			pile.append(c)
	if pile.size() > 1:
		await _shuffle(pile, false)
	_dealing = false
	_hurry = false


func _sweep_kitty() -> void:
	if _kitty == 0:
		return
	_kitty = 0
	var pile := _stock_nodes
	_stock_nodes = []
	var to := seat_anchor(maxi(int(view.dealer), 0)) * 1.5
	for c in pile:
		c.glide(c.transform.translated(to), 0.4 / _tempo(), 0.0, 0.1).tween_callback(c.queue_free)


func _event(e: Dictionary) -> void:
	var p: int = e.player
	var ids := _faces(e)
	match e.type:
		"hand_start":
			_trick = []
			_discards = []
			_melds = []
			_nest = []
			_up = -1
			_kitty = 0
			selected.clear()
			state_changed.emit()
		"turn_up":
			_place_stock()
			var top := _node(ids[0])
			top.stop()
			top.transform = _deck_spot(_stock_nodes.filter(func(c): return c.visible).size())
			if is_melding():
				_discards = ids
			else:
				_up = ids[0]
			place(0.4 / _tempo(), ids, 0.35)
			await _wait(0.26)
			Sound.play("place", 0.9, top.home.origin)
			await _wait(0.14)
		"bid":
			var text := str(e.a)
			if kind == "spades" and e.a == 0:
				text = tr("Blind nil") if e.b else tr("Nil")
			said.emit(p, text, 1)
			Sound.play("nil" if kind == "spades" and e.a == 0 else "bid")
			state_changed.emit()
			await _wait(0.55)
		"pass":
			said.emit(p, tr("Pass"), 0)
			Sound.play("knock", 0.8, seat_anchor(p))
			await _wait(0.38)
		"trump":
			said.emit(p, Games.suit_name(kind, e.a) + (tr(", alone") if e.b else ""), 2)
			_up = -1
			_sweep_kitty()
			for h in _hands.size():
				if h == ME:
					_hands[ME] = order_hand(_hands[ME])
			place(0.3)
			Sound.play("trump")
			state_changed.emit()
			await _wait(0.8)
		"take_nest":
			if kind == "blackbird":
				_nest = []
			_up = -1
			_hands[p].append_array(ids)
			if p == ME:
				_hands[ME] = order_hand(_hands[ME])
			Sound.play("gather", 0.9, seat_anchor(p))
			place(0.42, [], 0.25)
			await _wait(0.55)
		"give":
			for id in ids:
				_give_up(p, id)
				_hands[e.a].append(id)
			if e.last:
				_hands[ME] = order_hand(_hands[ME])
				Sound.play("slide", 1.0, seat_anchor(e.a))
				place(0.55, [], 0.3)
				await _wait(0.7)
		"discard":
			for id in ids:
				_give_up(p, id)
			if is_melding():
				_discards.append_array(ids)
				place(0.32, ids, 0.35)
				await _wait(0.12)
				Sound.play("place", 1.0, _pile_center())
				place(0.3, _hands[p] if not _hands[p].is_empty() else [-9])
				await _wait(0.34)
			else:
				for id in ids:
					var c := _node(id)
					c.set_held(false)
					var t := seat_anchor(p) * 1.35
					c.glide(Transform3D(_face_down(Basis.IDENTITY).scaled(Vector3.ONE * 0.7), t + Vector3.UP * 0.2), 0.4, 0.0, 0.3)
				Sound.play("slide", 1.0, seat_anchor(p))
				place(0.35, _hands[p])
				await _wait(0.42)
				for id in ids:
					cards[id].visible = false
		"play":
			var id: int = ids[0]
			_give_up(p, id)
			_trick.append({"player": p, "card": id})
			_pressed_card = -1
			_dragging = false
			var c := _node(id)
			c.visible = true
			c.set_held(false)
			c.set_dim(0.0)
			c.set_glow(Color.TRANSPARENT)
			c.glide(_trick_spot(p, _trick.size() - 1, id), 0.36 / speed, 0.0, 0.42, 0.0 if mine(p) else 0.5)
			Sound.play("slide", 0.8 * _travel(c), c.position)
			await _wait(0.2)
			Sound.play("place", 1.0 if p == ME else 0.85, c.home.origin)
			if mine(p):
				Sound.buzz(14)
			if not _hands[p].is_empty():
				place(0.28, _hands[p])
			state_changed.emit()
			await _wait(0.2)
		"trick":
			var win: Card3D
			for t in _trick:
				if t.player == p:
					win = _node(t.card)
			if win:
				win.set_glow(Color(1.0, 0.72, 0.28, 0.75))
			await _wait(0.62)
			Sound.play("trick", 1.0 if p == ME or (Games.INFO[kind].teams and p % 2 == 0) else 0.6)
			Sound.play("gather", 0.9, seat_anchor(p))
			if kind in ["blackbird", "hearts"] and e.a > 0:
				said.emit(p, "+%d" % e.a, 2)
			var to := seat_anchor(p) * Vector3(1.12, 1, 1.12)
			var k := 0
			for t in _trick:
				var c := _node(t.card)
				c.set_glow(Color.TRANSPARENT)
				c.glide(Transform3D(_face_down(Basis(Vector3.UP, seat_turn(p))).scaled(Vector3.ONE * 0.6), to + Vector3.UP * (0.03 + k * 0.01)), 0.42 / speed, k * 0.03, 0.3)
				k += 1
			await _wait(0.46)
			for t in _trick:
				cards[t.card].visible = false
			_trick = []
			state_changed.emit()
		"draw_stock":
			_stock = maxi(0, _stock - 1)
			for id in ids:
				_node(id).transform = _deck_spot(18)
				_hands[p].append(id)
			Sound.play("slide", 1.0, _deck_spot(18).origin)
			place(0.36, _hands[p], 0.35)
			state_changed.emit()
			await _wait(0.4)
		"draw_discard", "buy":
			for id in ids:
				_discards.erase(id)
				if not cards.has(id):
					_node(id).transform = _deck_spot(18)
				_hands[p].append(id)
			if e.type == "buy":
				said.emit(p, tr("I'll buy that"), 2)
				state_changed.emit()
			Sound.play("slide", 1.0, _pile_center())
			place(0.4, _hands[p], 0.35)
			place(0.2, _discards if not _discards.is_empty() else [-9])
			await _wait(0.46)
		"meld", "lay_off":
			for id in ids:
				_give_up(p, id)
			if e.type == "meld":
				while _melds.size() <= e.a:
					_melds.append({"owner": p, "cards": []})
				_melds[e.a] = {"owner": p, "cards": ids}
			else:
				_melds[e.a].cards = Array(view.melds[e.a].cards) if view.melds.size() > e.a else _melds[e.a].cards + ids
				for id in ids:
					if id not in _melds[e.a].cards:
						_melds[e.a].cards.append(id)
				_melds[e.a].cards = _melds[e.a].cards.filter(func(id): return not _held_anywhere(id))
			Sound.play("slide", 0.8, seat_anchor(p))
			place(0.42, [], 0.3)
			state_changed.emit()
			await _wait(0.28)
			if cards.has(ids[0]):
				Sound.play("place", 0.9, cards[ids[0]].home.origin)
			await _wait(0.22)
		"reshuffle":
			note.emit(tr("The discards become the new stock"))
			await _restock()
		"note":
			match e.text:
				"moon":
					note.emit(tr("You shot the moon") if mine(p) else tr("%s shot the moon") % people[p].name)
				"turned_down":
					if _up >= 0:
						var c := _node(_up)
						c.glide(Transform3D(_face_down(Basis.IDENTITY).scaled(Vector3.ONE * 1.1), Vector3(0, 0.03, 0)), 0.35, 0.0, 0.4)
						_up = -1
						await _wait(0.4)
						c.visible = false
				"redeal":
					note.emit(tr("Everyone passed. New deal"))
					await _wait(0.8)


func _held_anywhere(id: int) -> bool:
	for h in _hands:
		if id in h:
			return true
	return false


func _clear_marks() -> void:
	for id in cards:
		cards[id].set_dim(0.0)
		cards[id].set_glow(Color.TRANSPARENT)


func legal_cards() -> Array:
	var out := []
	if _hands.is_empty():
		return out
	for id in _hands[ME]:
		if engine.is_legal({"type": "play", "cards": PackedInt32Array([id])}):
			out.append(id)
	return out


func _refresh_legal() -> void:
	if is_dice():
		for i in dice.size():
			var state: int = view.dice_state[i] if i < view.dice_state.size() else 0
			var glow := 1.0 if state == 1 else (0.55 if i in hint_card or i in selected and state == 0 else 0.0)
			dice[i].set_glow(minf(glow + (0.35 if i == cursor and Desk.keys else 0.0), 1.0))
		return
	if _hands.is_empty():
		return
	var playing: bool = view.phase == "play" and not is_melding()
	var legal := legal_cards() if playing and human else []
	for id in _hands[ME]:
		var c := _node(id)
		c.set_dim(1.0 if playing and human and id not in legal else 0.0)
		if id in hint_card:
			c.set_glow(Color(0.45, 0.9, 0.62, 1.0))
		elif id in selected:
			c.set_glow(Color(1.0, 0.72, 0.28, 0.9))
		elif id == cursor and Desk.keys:
			c.set_glow(Color(0.82, 0.88, 1.0, 0.75))
		else:
			c.set_glow(Color.TRANSPARENT)


func limit() -> int:
	match view.phase:
		"give":
			return 3
		"nest":
			return 5
		"dealer_discard":
			return 1
	if is_melding():
		return 16 if view.phase == "play" else 0
	return 1


func select(id: int) -> void:
	if id in selected:
		selected.erase(id)
	else:
		if limit() == 1:
			selected.clear()
		elif selected.size() >= limit():
			return
		selected.append(id)
	Sound.play("lift")
	place(0.16, _hands[ME])
	_refresh_legal()
	selection_changed.emit()


func clear_selection() -> void:
	selected.clear()
	place(0.16, _hands[ME])
	_refresh_legal()
	selection_changed.emit()


func card_at(point: Vector2) -> int:
	if _hands.is_empty() or _dealing or watching:
		return -1
	var ids: Array = _hands[ME]
	for i in range(ids.size() - 1, -1, -1):
		var s := _hand_spot(i, ids.size(), 0.15 if ids[i] in selected else 0.0)
		var local: Vector2 = (point - s.at).rotated(-s.tilt)
		var h: float = s.width * Card3D.SIZE.y / Card3D.SIZE.x
		if absf(local.x) <= s.width * 0.5 and absf(local.y) <= h * 0.5:
			return ids[i]
	return -1


func _table_target(point: Vector2) -> Dictionary:
	var p := world.ray_point(point)
	if is_melding():
		var pile := _pile_center()
		var r := Vector2(Card3D.SIZE.x, Card3D.SIZE.y) * _pile_scale() * 0.62
		for side in [-1, 1]:
			var d := p - pile - Vector3(0.52 * _pile_scale() * side, 0, 0)
			if absf(d.x) < r.x and absf(d.z) < r.y:
				return {"pile": "stock" if side < 0 else "discard"}
		var layout := _meld_layout()
		for m in layout.size():
			var l: Dictionary = layout[m]
			var x0: float = l.x + l.shift
			var x1: float = x0 + (Card3D.SIZE.x + (l.count - 1) * 0.27) * l.scale
			if p.x > x0 - 0.08 and p.x < x1 + 0.08 and absf(p.z - l.z) < Card3D.SIZE.y * l.scale * 0.6:
				return {"meld": m}
	return {}


func _unhandled_input(event: InputEvent) -> void:
	if paused or not _alive:
		return
	if _dealing:
		if event is InputEventMouseButton and event.pressed:
			_hurry = true
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press = event.position
			_dragging = false
			_pressed_card = -1 if is_dice() or peeking else card_at(event.position)
		else:
			_release(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		if human and not is_dice() and not selected.is_empty() and _pressed_card < 0:
			clear_selection()
	elif event is InputEventMouseMotion and _pressed_card < 0 and event.button_mask == 0 and event.device != InputEvent.DEVICE_ID_EMULATION:
		_hover(event.position)
	elif event is InputEventMouseMotion and _pressed_card >= 0 and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		if not _dragging and event.position.distance_to(_press) > 22.0:
			_dragging = true
			_reveal(_pressed_card)
			Sound.play("lift")
		if _dragging:
			_drag(event.position)


func _aim(id: int) -> void:
	if id == cursor:
		return
	var was := cursor
	cursor = id
	if is_dice():
		_refresh_legal()
		return
	var moved := []
	for c in [was, id]:
		if c >= 0 and c in _hands[ME]:
			moved.append(c)
	if not moved.is_empty():
		place(0.12, moved)
	_refresh_legal()


func _hover(point: Vector2) -> void:
	var over := -1
	if human and not peeking and not is_dice():
		over = card_at(point)
	_aim(over)
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if over >= 0 else Input.CURSOR_ARROW)


func step(by: int) -> void:
	if not human or peeking or view.phase == "roll" or limit() <= 0:
		return
	var row := []
	if is_dice():
		for i in 6:
			if int(view.dice_state[i]) != 2:
				row.append(i)
		row.sort_custom(func(a, b): return dice[a].global_position.x < dice[b].global_position.x)
	else:
		row = _hands[ME]
	if row.is_empty():
		return
	var at := row.find(cursor)
	_perch = posmod(at + by, row.size()) if at >= 0 else clampi(_perch, 0, row.size() - 1)
	_aim(row[_perch])


func press() -> bool:
	if not human or cursor < 0:
		return false
	if is_dice():
		_keep(cursor)
		return true
	if cursor not in _hands[ME]:
		return false
	_tap(cursor)
	return true


func _drag(point: Vector2) -> void:
	var c := _node(_pressed_card)
	c.stop()
	c.set_held(true)
	var m := hand_metrics(_hands[ME].size())
	var lean := clampf((point.x - _press.x) * 0.0006, -0.2, 0.2)
	c.transform = c.transform.interpolate_with(world.hold_transform(point, m.width * 1.08, lean, 40), 0.5)
	var zone: float = _ui.end.y - m.height * (1.25 if m.rows == 1 else 1.6)
	if point.y > zone:
		var ids: Array = _hands[ME]
		var from := ids.find(_pressed_card)
		var row := 0
		if m.rows == 2:
			row = 0 if point.y < _ui.end.y - m.height * 0.85 else 1
		var in_row: int = mini(m.per_row, ids.size() - row * m.per_row)
		var column := clampi(roundi((point.x - _ui.get_center().x) / m.step + (in_row - 1) * 0.5), 0, in_row - 1)
		var to: int = clampi(row * m.per_row + column, 0, ids.size() - 1)
		if to != from:
			ids.remove_at(from)
			ids.insert(to, _pressed_card)
			place(0.18, ids)


func _release(point: Vector2) -> void:
	var id := _pressed_card
	var dragged := _dragging
	_pressed_card = -1
	_dragging = false
	if is_dice():
		_tap_die(point)
		return
	if id >= 0:
		if dragged:
			var m := hand_metrics(_hands[ME].size())
			if human and point.y < _ui.end.y - m.height * (1.25 if m.rows == 1 else 1.6):
				if _throw(id, point):
					return
			place(0.24, _hands[ME])
			return
		_tap(id)
		return
	if human:
		var target := _table_target(point)
		if target.has("pile"):
			if view.phase == "draw":
				submit({"type": "draw_stock" if target.pile == "stock" else "draw_discard"})
			elif target.pile == "discard" and selected.size() == 1:
				submit({"type": "discard", "cards": PackedInt32Array(selected)})
			elif target.pile == "discard" and view.phase == "buy":
				submit({"type": "buy"})
		elif target.has("meld") and selected.size() == 1:
			submit({"type": "lay_off", "a": target.meld, "cards": PackedInt32Array(selected)})


func _tap(id: int) -> void:
	if not human:
		return
	if view.phase == "play" and not is_melding():
		var move := {"type": "play", "cards": PackedInt32Array([id])}
		if not engine.is_legal(move):
			Sound.buzz(30)
			note.emit(_why_not(id))
			return
		if id in selected or Config.get_value("play", "one_tap"):
			submit(move)
		else:
			select(id)
	elif limit() > 0:
		select(id)


func _throw(id: int, point: Vector2) -> bool:
	if view.phase == "play" and not is_melding():
		if submit({"type": "play", "cards": PackedInt32Array([id])}):
			return true
		note.emit(_why_not(id))
		return false
	if is_melding() and view.phase == "play":
		var target := _table_target(point)
		if target.has("meld"):
			return submit({"type": "lay_off", "a": target.meld, "cards": PackedInt32Array([id])})
		if target.get("pile", "") == "discard":
			return submit({"type": "discard", "cards": PackedInt32Array([id])})
	return false


func _why_not(_id: int) -> String:
	if not view.trick.is_empty():
		var lead: int = view.trick[0].card
		for id in legal_cards():
			if Games.suit(kind, id) == Games.suit(kind, lead):
				return tr("You have to follow %s") % Games.suit_name(kind, Games.suit(kind, lead)).to_lower()
		if kind == "hearts" and view.tricks[0] + view.tricks[1] + view.tricks[2] + view.tricks[3] == 0:
			return tr("No points on the first trick")
		return tr("That card can't be played now")
	if kind == "hearts":
		var first := true
		for t in view.tricks:
			first = first and t == 0
		return tr("The two of clubs leads the first trick") if first else tr("Hearts haven't been broken yet")
	if kind == "spades":
		return tr("Spades haven't been broken yet")
	return tr("That card can't be played now")


func lay_off_target(id: int) -> int:
	for m in view.melds.size():
		if engine.is_legal({"type": "lay_off", "a": m, "cards": PackedInt32Array([id])}):
			return m
	return -1


func _dice_home(slot: int) -> Vector3:
	return Vector3((slot - 2.5) * 0.74, 0, world.half.y * (0.46 if world.portrait else 0.46))


func _make_dice() -> void:
	if dice.is_empty():
		for i in 6:
			var d := Dice3D.new(world)
			world.add_child(d)
			d.scale = Vector3.ONE
			dice.append(d)
			d.settle(i + 1, _dice_home(i), 0.0)
			_dice_spots.append({"at": _dice_home(i), "turn": 0.0})


func _adopt_dice() -> void:
	_make_dice()
	if view.dice.size() == 6:
		_refresh_legal()


func _place_dice(_time: float) -> void:
	_make_dice()
	for i in 6:
		var state: int = view.dice_state[i] if view.has("dice_state") and i < view.dice_state.size() else 2
		var value: int = view.dice[i] if view.has("dice") and i < view.dice.size() and view.dice[i] > 0 else i + 1
		if state != 0:
			_dice_spots[i].at = _dice_home(i)
		dice[i].settle(value, _dice_spots[i].at, _dice_spots[i].turn)


func _throw_paths(from: Vector3, count: int) -> Array:
	var ahead := Vector3(-from.x, 0, -from.z).normalized()
	var across := Vector3(-ahead.z, 0, ahead.x)
	var lanes := (count + 1) / 2
	var best := []
	var widest := -1.0
	for attempt in 40:
		var spots := _dice_landing(count)
		spots.sort_custom(func(p, q): return across.dot(p) < across.dot(q))
		for i in range(0, count - 1, 2):
			if ahead.dot(spots[i]) > ahead.dot(spots[i + 1]):
				var swap: Vector3 = spots[i]
				spots[i] = spots[i + 1]
				spots[i + 1] = swap
		var paths := []
		for k in count:
			paths.append([from + across * ((k / 2 - (lanes - 1) * 0.5) * 0.85) + ahead * (k % 2) * 0.85, spots[k]])
		var gap := 9.0
		for i in count:
			for j in i:
				var a: Vector3 = paths[i][0] - paths[j][0]
				var b: Vector3 = paths[i][1] - paths[j][1]
				gap = minf(gap, Geometry3D.get_closest_point_to_segment(Vector3.ZERO, a, b).length())
		if gap > widest:
			widest = gap
			best = paths
		if gap > 0.72:
			break
	return best


func _dice_landing(count: int) -> Array:
	var spots := []
	for tries in 400:
		if spots.size() >= count:
			return spots
		var s := Vector3(_rng.randf_range(-1.8, 1.8), 0, _rng.randf_range(-1.15, 0.7)) if world.portrait else Vector3(_rng.randf_range(-2.4, 2.4), 0, _rng.randf_range(-1.35, 0.2))
		if spots.all(func(o): return o.distance_to(s) > 0.84):
			spots.append(s)
	spots.clear()
	for i in count:
		spots.append(Vector3((i % 3 - 1) * 1.15 + _rng.randf_range(-0.12, 0.12), 0, (i / 3) * 1.1 - 0.75 + _rng.randf_range(-0.1, 0.1)))
	return spots


func _dice_event(e: Dictionary) -> void:
	_make_dice()
	match e.type:
		"roll":
			var from := seat_anchor(e.player) * Vector3(0.9, 1, 0.8) + Vector3.UP * 0.9
			var k := 0
			var last: Tween
			var path := _throw_paths(from, e.cards.size())
			for i in 6:
				if int(e.b) & (1 << i):
					dice[i].set_glow(0.0)
					dice[i].slide(path[k][0], 0.24 / _tempo(), 0.3)
					k += 1
			Sound.play("dice_shake", 1.0, from, _pitch())
			await _wait(0.26)
			if not _alive:
				return
			k = 0
			for i in 6:
				if not (int(e.b) & (1 << i)):
					continue
				var turn := _rng.randf_range(-PI, PI)
				_dice_spots[i] = {"at": path[k][1], "turn": turn}
				last = dice[i].throw(path[k][0], path[k][1], e.cards[k], turn, _rng.randf_range(1.05, 1.1) / speed, _rng)
				k += 1
			await _wait(1.35)
		"keep":
			var rank := 0
			for i in 6:
				var kept: bool = int(e.b) & (1 << i) != 0
				var state: int = view.dice_state[i] if i < view.dice_state.size() else 0
				if state != 0 and not kept:
					continue
				var goal: Vector3 = _dice_home(i) if kept else _dice_spots[i].at
				dice[i].set_glow(1.0 if kept else 0.0)
				if not dice[i].bound_for(goal):
					var beside := kept and range(6).any(func(j): return absi(i - j) == 1 and int(e.b) & (1 << j))
					dice[i].slide(goal, 0.34, 0.5 + (rank % 3) * 0.4).tween_callback(Sound.play.bind("dice_dice" if beside else "dice_felt", 0.9 if beside else 0.4, goal))
					rank += 1
			state_changed.emit()
			await _wait(0.34 if e.player != ME else 0.05)
		"bust":
			said.emit(e.player, tr("Bust"), 3)
			Sound.play("bust")
			state_changed.emit()
			await _wait(1.0)
		"bank":
			said.emit(e.player, "+%d" % e.a, 1)
			Sound.play("dice_rail", 1.0, seat_anchor(e.player))
			Sound.play("trick")
			state_changed.emit()
			await _wait(0.8)
		"note":
			if e.text == "final_round":
				note.emit(tr("Last turn for everyone else"))
			elif e.text == "sudden_death":
				note.emit(tr("Tied. One more round"))


func _tap_die(point: Vector2) -> void:
	if not human or view.phase == "roll":
		return
	var best := -1
	var near := 110.0
	for i in 6:
		if int(view.dice_state[i]) == 2:
			continue
		var d := world.camera.unproject_position(dice[i].global_position).distance_to(point)
		if d < near:
			near = d
			best = i
	if best >= 0:
		_keep(best)


func _keep(best: int) -> void:
	if best in selected:
		selected.erase(best)
	else:
		selected.append(best)
	hint_card = []
	var move := {"type": "keep", "cards": PackedInt32Array(selected)}
	Sound.play("tap")
	if engine.is_legal(move):
		engine.play(move)
		_kept = move
		view = engine.view()
		for e in engine.take_events():
			_dice_event(e)
	else:
		_refresh_legal()
	selection_changed.emit()


func dice_ready() -> bool:
	if view.phase != "choose":
		return false
	var kept := []
	for i in 6:
		if int(view.dice_state[i]) == 1:
			kept.append(i)
	var mine := selected.duplicate()
	mine.sort()
	return kept == mine
