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

var world: World
var engine: CardEngine
var kind := ""
var seats := 4
var options := {}
var people: Array = []
var view := {}
var human := false
var paused := false
var autoplay := false
var speed := 1.0
var level := 2
var selected: Array[int] = []
var cards := {}
var dice: Array[Dice3D] = []
var sort_by_rank := false
var peeking := false
var mismatches := 0
var hint_card := []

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


func begin(w: World, game: String, players: int, opts: Dictionary, saved = null) -> void:
	world = w
	kind = game
	seats = players
	options = opts
	engine = CardEngine.new()
	level = int(Config.get_value("play", "level"))
	speed = [0.65, 1.0, 1.7][int(Config.get_value("play", "speed"))]
	world.deck_material = world.bird_material if kind == "blackbird" else world.card_material
	_rng.randomize()
	people = [{"name": tr("You"), "bold": 0.0}]
	if saved:
		people = saved.people
		seats = int(saved.engine.players)
		options = saved.engine.options
	else:
		var pool := Games.PEOPLE.duplicate()
		pool.shuffle()
		for i in seats - 1:
			people.append({"name": pool[i][0], "bold": pool[i][1]})
	if saved and engine.load_state(saved.engine):
		_teach()
		_adopt()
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
	if autoplay:
		return
	for s in seats:
		Config.store_profile(kind, "you" if s == ME else people[s].name, engine.get_profile(s))
	Config.save_profiles()


func store() -> void:
	if autoplay:
		return
	if view.get("match_over", false):
		Config.save_match(null)
	else:
		Config.save_match({"engine": engine.save_state(), "people": people})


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
	elif section == "table":
		for id in cards:
			cards[id].set_back(int(Config.get_value("table", "back")))
		for c in _stock_nodes:
			c.set_back(int(Config.get_value("table", "back")))


func set_area(ui: Rect2) -> void:
	_ui = ui
	if not _hands.is_empty() or not dice.is_empty():
		place(0.0)


func is_dice() -> bool:
	return kind == "ten_thousand"


func is_melding() -> bool:
	return kind == "rummy" or kind == "shanghai"


func hand(seat: int) -> Array:
	return _hands[seat] if seat < _hands.size() else []


func _wait(seconds: float) -> void:
	var left := seconds / speed
	while left > 0.0 and _alive:
		await get_tree().process_frame
		if not paused:
			left -= get_process_delta_time()


func _run() -> void:
	while _alive:
		view = engine.view()
		await _animate(engine.take_events())
		if not _alive:
			return
		view = engine.view()
		_adopt(true)
		state_changed.emit()
		if engine.hand_over():
			remember()
			store()
			hand_finished.emit()
			return
		var seat := engine.turn()
		if seat == ME and not autoplay:
			human = true
			selected.clear()
			_refresh_legal()
			store()
			human_turn.emit()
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


func submit(move: Dictionary) -> bool:
	if not human or not engine.is_legal(move):
		return false
	human = false
	hint_card = []
	selected.clear()
	engine.play(move)
	store()
	human_done.emit()
	_clear_marks()
	_run()
	return true


func proceed() -> void:
	if engine.match_over():
		return
	for id in cards:
		cards[id].glide(_deck_spot(0), 0.35)
	engine.next_hand()
	_run()


func hint() -> Dictionary:
	if not human or _hinting:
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
		c.setup(id, Games.layer(kind, id), int(Config.get_value("table", "back")), world.deck_material)
		c.deck = 0
		c.transform = _deck_spot(0)
		cards[id] = c
	return cards[id]


func _face_down(b: Basis) -> Basis:
	return b * Basis(Vector3.BACK, PI)


func _deck_spot(order: int) -> Transform3D:
	var at := Vector3(0, 0.01 + order * 0.0075, -0.1)
	if is_melding():
		at += _pile_center() + Vector3(-0.52 * _pile_scale(), 0, 0)
		at.z += 0.1
	return Transform3D(_face_down(Basis.IDENTITY).scaled(Vector3.ONE * (_pile_scale() if is_melding() else 1.1)), at)


func _pile_center() -> Vector3:
	return Vector3(0, 0, -world.half.y * (0.50 if world.portrait else 0.42)) if is_melding() else Vector3.ZERO


func _pile_scale() -> float:
	return 1.05 if world.portrait else 1.0


func seat_side(seat: int) -> Vector2:
	match seats:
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
	var at := Vector3(side.x * 0.62 * k * 0.72, 0.012 + order * 0.008, side.y * 0.62 * k * 0.66 - 0.05)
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
	var room := v.x - (70.0 if tall else 790.0)
	var per_row := ceili(count / float(rows))
	if per_row < 5:
		width *= 1.12
	var step := minf(width * 0.66, (room - width) / maxf(per_row - 1, 1))
	return {"rows": rows, "width": width, "step": step, "per_row": per_row, "height": width * Card3D.SIZE.y / Card3D.SIZE.x}


func _hand_spot(index: int, count: int, raised: bool) -> Dictionary:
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
	var at := Vector2(_ui.get_center().x + u * m.step, base + bow - (m.height * 0.15 if raised else 0.0))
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
	var out := ids.duplicate()
	var trump: int = view.get("trump", -1)
	out.sort_custom(func(a, b):
		var sa := Games.suit(kind, a)
		var sb := Games.suit(kind, b)
		var ra := Games.rank(kind, a)
		var rb := Games.rank(kind, b)
		if kind == "euchre" and trump >= 0:
			for pair in [[a, sa, ra], [b, sb, rb]]:
				if pair[2] == 11 and pair[1] == 3 - trump:
					if pair[0] == a:
						sa = trump
						ra = 15
					else:
						sb = trump
						rb = 15
				elif pair[2] == 11 and pair[1] == trump:
					if pair[0] == a:
						ra = 16
					else:
						rb = 16
		if sort_by_rank:
			return ra < rb if ra != rb else (sa < sb if sa != sb else a < b)
		var order := [0, 1, 3, 2, 4] if kind != "blackbird" else [0, 1, 2, 3, 4]
		if sa != sb:
			return order[sa] < order[sb]
		return ra < rb if ra != rb else a < b)
	return out


func resort() -> void:
	sort_by_rank = not sort_by_rank
	if not _hands.is_empty():
		_hands[ME] = order_hand(_hands[ME])
		place(0.3)


func place(time := 0.34, only: Array = [], lift := 0.0, stagger := 0.0) -> void:
	if is_dice():
		_place_dice(time)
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
			if seat == ME:
				var metric := hand_metrics(ids.size())
				var last: bool = i == ids.size() - 1 or i % int(metric.per_row) == int(metric.per_row) - 1
				c.set_cover(9.0 if last or ids[i] in selected and ids[i + 1] not in selected else (metric.step / metric.width - 0.5) * Card3D.SIZE.x)
				if id == _pressed_card and _dragging:
					continue
				var s := _hand_spot(i, ids.size(), id in selected)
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


func _is_blind() -> bool:
	return peeking


func look() -> void:
	peeking = false
	place(0.4)


func _adopt(check := false) -> void:
	view = engine.view()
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


func _deal(deals: Array) -> void:
	_hands = []
	for s in seats:
		_hands.append([])
	var most := 0
	for d in deals:
		_hands[d.player] = Array(d.cards)
		most = maxi(most, d.cards.size())
	if kind == "blackbird":
		_nest = Array(view.nest)
	_stock = view.stock
	for id in cards:
		cards[id].stop()
		cards[id].set_held(false)
		cards[id].set_dim(0.0)
		cards[id].set_glow(Color.TRANSPARENT)
		cards[id].transform = _deck_spot(id % 20)
		cards[id].visible = true
	var order := 0
	for h in _hands:
		for id in h:
			_node(id).transform = _deck_spot(order % 40)
			order += 1
	for id in _nest:
		_node(id).transform = _deck_spot(order % 40)
	_place_stock()
	Sound.play("shuffle", 0.8)
	await _wait(0.55)
	peeking = kind == "spades" and engine.is_legal({"type": "blind_nil"}) and not autoplay
	if kind == "spades" and not autoplay and not peeking:
		peeking = int(options.get("blind_nil", 1)) == 1 and view.scores[1] - view.scores[0] >= 100
	var pace := 0.042 if most * seats < 60 else 0.024
	var beat := 0
	for k in most:
		for d in deals:
			if k >= d.cards.size() or not _alive:
				continue
			var id: int = d.cards[k]
			var c := _node(id)
			if d.player == ME:
				var s := _hand_spot(k, _hands[ME].size(), false)
				c.set_held(true)
				var t := world.hold_transform(s.at, s.width, s.tilt, s.order)
				if peeking:
					t.basis = _face_down(t.basis)
				c.glide(t, 0.36 / speed, 0.0, 0.0, 0.6)
			else:
				c.glide(_rival_spot(d.player, k, d.cards.size()), 0.34 / speed, 0.0, 0.35, 1.2)
			if beat % 2 == 0:
				Sound.play("slide", 0.7)
			beat += 1
			await _wait(pace)
	if not _nest.is_empty():
		place(0.35, _nest, 0.2)
	await _wait(0.38)
	_hands[ME] = order_hand(_hands[ME])
	place(0.32, _hands[ME])
	await _wait(0.34)


func _event(e: Dictionary) -> void:
	var p: int = e.player
	var ids := Array(e.cards)
	match e.type:
		"hand_start":
			_trick = []
			_discards = []
			_melds = []
			_nest = []
			_up = -1
			selected.clear()
			state_changed.emit()
		"turn_up":
			if is_melding():
				_discards = ids
				place(0.3, ids, 0.3)
			else:
				_up = ids[0]
				_node(_up).transform = _deck_spot(4)
				place(0.4, ids, 0.5)
			Sound.play("place")
			await _wait(0.4)
		"bid":
			var text := str(e.a)
			if kind == "spades" and e.a == 0:
				text = tr("Blind nil") if e.b else tr("Nil")
			said.emit(p, text, 1)
			state_changed.emit()
			await _wait(0.55)
		"pass":
			said.emit(p, tr("Pass"), 0)
			await _wait(0.38)
		"trump":
			said.emit(p, Games.suit_name(kind, e.a) + (tr(", alone") if e.b else ""), 2)
			_up = -1
			for h in _hands.size():
				if h == ME:
					_hands[ME] = order_hand(_hands[ME])
			place(0.3)
			Sound.play("turn")
			state_changed.emit()
			await _wait(0.8)
		"take_nest":
			if kind == "blackbird":
				_nest = []
			_up = -1
			_hands[p].append_array(ids)
			if p == ME:
				_hands[ME] = order_hand(_hands[ME])
			Sound.play("slide")
			place(0.42, [], 0.25)
			await _wait(0.55)
		"give":
			for id in ids:
				_hands[p].erase(id)
				_hands[e.a].append(id)
			if p == seats - 1:
				_hands[ME] = order_hand(_hands[ME])
				Sound.play("slide")
				place(0.55, [], 0.3)
				await _wait(0.7)
		"discard":
			for id in ids:
				_hands[p].erase(id)
			if is_melding():
				_discards.append_array(ids)
				place(0.32, ids, 0.35)
				await _wait(0.12)
				Sound.play("place")
				place(0.3, _hands[p] if not _hands[p].is_empty() else [-9])
				await _wait(0.34)
			else:
				for id in ids:
					var c := _node(id)
					c.set_held(false)
					var t := seat_anchor(p) * 1.35
					c.glide(Transform3D(_face_down(Basis.IDENTITY).scaled(Vector3.ONE * 0.7), t + Vector3.UP * 0.2), 0.4, 0.0, 0.3)
				Sound.play("slide")
				place(0.35, _hands[p])
				await _wait(0.42)
				for id in ids:
					cards[id].visible = false
		"play":
			var id: int = ids[0]
			_hands[p].erase(id)
			_trick.append({"player": p, "card": id})
			_pressed_card = -1
			_dragging = false
			var c := _node(id)
			c.visible = true
			c.set_held(false)
			c.set_dim(0.0)
			c.set_glow(Color.TRANSPARENT)
			c.glide(_trick_spot(p, _trick.size() - 1, id), 0.36 / speed, 0.0, 0.42, 0.5 if p != ME else 0.0)
			Sound.play("slide", 0.8)
			await _wait(0.2)
			Sound.play("place")
			if p == ME:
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
			Sound.play("trick", 0.7)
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
			Sound.play("slide")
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
			Sound.play("slide")
			place(0.4, _hands[p], 0.35)
			place(0.2, _discards if not _discards.is_empty() else [-9])
			await _wait(0.46)
		"meld", "lay_off":
			for id in ids:
				_hands[p].erase(id)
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
			Sound.play("place")
			Sound.play("slide", 0.6)
			place(0.42, [], 0.3)
			state_changed.emit()
			await _wait(0.5)
		"reshuffle":
			Sound.play("shuffle")
			note.emit(tr("The discards become the new stock"))
			var top := _discards.slice(-1)
			for id in _discards.slice(0, -1):
				cards[id].glide(_deck_spot(6), 0.4)
			await _wait(0.45)
			for id in _discards.slice(0, -1):
				cards[id].visible = false
			_discards = top
			_stock = view.stock
			_place_stock()
		"note":
			match e.text:
				"moon":
					note.emit(tr("%s shot the moon") % people[p].name if p != ME else tr("You shot the moon"))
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
			dice[i].set_glow(1.0 if state == 1 else (0.5 if i in hint_card else 0.0))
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
	Sound.play("slide", 0.35)
	place(0.16, _hands[ME])
	_refresh_legal()
	selection_changed.emit()


func clear_selection() -> void:
	selected.clear()
	place(0.16, _hands[ME])
	_refresh_legal()
	selection_changed.emit()


func card_at(point: Vector2) -> int:
	if _hands.is_empty():
		return -1
	var ids: Array = _hands[ME]
	for i in range(ids.size() - 1, -1, -1):
		var s := _hand_spot(i, ids.size(), ids[i] in selected)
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
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press = event.position
			_dragging = false
			_pressed_card = -1 if is_dice() or peeking else card_at(event.position)
		else:
			_release(event.position)
	elif event is InputEventMouseMotion and _pressed_card >= 0 and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		if not _dragging and event.position.distance_to(_press) > 22.0:
			_dragging = true
			Sound.play("slide", 0.4)
		if _dragging:
			_drag(event.position)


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


func _dice_event(e: Dictionary) -> void:
	_make_dice()
	match e.type:
		"roll":
			var from := seat_anchor(e.player) * Vector3(0.9, 1, 0.8) + Vector3.UP * 0.9
			var k := 0
			var last: Tween
			Sound.play("dice")
			var spots := []
			for tries in 400:
				if spots.size() >= e.cards.size():
					break
				var s := Vector3(_rng.randf_range(-1.8, 1.8), 0, _rng.randf_range(-1.15, 0.7)) if world.portrait else Vector3(_rng.randf_range(-2.4, 2.4), 0, _rng.randf_range(-1.35, 0.2))
				var clear := true
				for o in spots:
					clear = clear and o.distance_to(s) > 0.84
				if clear:
					spots.append(s)
			if spots.size() < e.cards.size():
				spots.clear()
				for i in e.cards.size():
					spots.append(Vector3((i % 3 - 1) * 1.15 + _rng.randf_range(-0.12, 0.12), 0, (i / 3) * 1.1 - 0.75 + _rng.randf_range(-0.1, 0.1)))
			for i in 6:
				if not (int(e.b) & (1 << i)):
					continue
				var turn := _rng.randf_range(-PI, PI)
				_dice_spots[i] = {"at": spots[k], "turn": turn}
				dice[i].set_glow(0.0)
				last = dice[i].throw(from + Vector3(_rng.randf_range(-0.3, 0.3), _rng.randf_range(0, 0.3), 0), spots[k], e.cards[k], turn, _rng.randf_range(0.95, 1.25) / speed, _rng)
				k += 1
			await _wait(1.35)
		"keep":
			for i in 6:
				var kept: bool = int(e.b) & (1 << i) != 0
				var state: int = view.dice_state[i] if i < view.dice_state.size() else 0
				if kept:
					dice[i].slide(_dice_home(i), 0.28)
					dice[i].set_glow(1.0)
				elif state == 0:
					dice[i].slide(_dice_spots[i].at, 0.28)
					dice[i].set_glow(0.0)
			Sound.play("place", 0.7)
			state_changed.emit()
			await _wait(0.34 if e.player != ME else 0.05)
		"bust":
			said.emit(e.player, tr("Bust"), 3)
			Sound.play("lose", 0.6)
			state_changed.emit()
			await _wait(1.0)
		"bank":
			said.emit(e.player, "+%d" % e.a, 1)
			Sound.play("trick", 0.8)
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
	if best < 0:
		return
	if best in selected:
		selected.erase(best)
	else:
		selected.append(best)
	hint_card = []
	var move := {"type": "keep", "cards": PackedInt32Array(selected)}
	Sound.play("click")
	if engine.is_legal(move):
		engine.play(move)
		view = engine.view()
		for e in engine.take_events():
			_dice_event(e)
	else:
		for i in 6:
			if int(view.dice_state[i]) != 2:
				dice[i].set_glow(0.55 if i in selected else 0.0)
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
