extends RefCounted

var stage: Node
var main: Node
var guests: Array


func _table(what: Callable, name: String, limit := 40.0) -> void:
	await stage._until(what, name, limit)


func _expect(ok: bool, what: String) -> void:
	print("SEATS ok   " if ok else "SEATS FAIL ", what)
	if not ok:
		stage.faults += 1


func _shot(name: String) -> void:
	await stage._wait(0.8)
	if stage.args.has("out") and DisplayServer.get_name() != "headless":
		await stage._shot(name)


func _top() -> Sheet:
	return main.get_tree().get_nodes_in_group("sheets")[-1]


func _press(text: String) -> void:
	await stage._wait(0.4)
	for b in _top().find_children("*", "Button", true, false):
		if b.text == text and b.is_visible_in_tree():
			b.pressed.emit()
			return
	_expect(false, "a button that says " + text)


func _chip(seat: int) -> void:
	for b in _top().find_children("*", "Button", true, false):
		if b.has_meta("seat") and b.get_meta("seat") == seat:
			b.pressed.emit()
			return
	_expect(false, "a chip for seat %d" % seat)


func _faces() -> bool:
	var g: Match = main.game
	return not g._dealing and g._hands.any(func(h): return h.any(func(id): return g.cards.has(id) and g.cards[id].visible and g.cards[id].home.basis.y.y > 0.0 or id < Match.BLANK and g.kind not in ["rummy", "shanghai", "euchre"]))


func _watch(kinds: PackedStringArray) -> void:
	await stage._gather(["Ada", "Bo"])
	stage.guests[0].eager = false
	stage.guests[0].pace = 1.2
	for kind in kinds:
		await stage._sit_down(kind)
		stage.guests[0].net.join(Online.code)
		await _table(func(): return Online.table.players.filter(func(p): return p != null).size() == 2, "guest")
		Online.tell({"t": "stand"})
		await _table(func(): return Online.watching(), "standing")
		main.lobby._start.pressed.emit()
		await _table(func(): return main.game != null and main.game.watching, kind + " opens")
		var shown := 0
		var from := -1
		var end := Time.get_ticks_msec() + 75000
		var taken := false
		while Time.get_ticks_msec() < end and not main.game.view.get("hand_over", false):
			from = Online.seq if from < 0 else from
			if not main.game.is_dice() and _faces():
				shown += 1
			if not taken and not main.game._dealing and Online.seq > from + 14:
				taken = true
				await _shot("watch_" + kind)
			await main.get_tree().process_frame
		await stage._wait(1.5)
		_expect(shown == 0 and main.game.mismatches == 0 and taken and Online.seq > from + 10, "%s watched for %d moves, hands shown %d, mismatches %d" % [kind, Online.seq - from, shown, main.game.mismatches])
		if main.game.view.hand_over:
			await _shot("result_" + kind)
			await _press("Take a seat")
			SeatMap.ask(Online.table.players.find(null))
			await _press("Sit down")
			await _table(func(): return not Online.watching() and main.game and not main.game.watching, "sitting down between hands")
			await _shot("joined_" + kind)
		stage.guests[0].quit()
		main.leave()
		await stage._wait(0.4)
	print("SEATS faults=%d" % stage.faults)


func run(director: Node) -> void:
	stage = director
	main = stage.main
	if stage.args.seats != "1":
		Config.data.play.speed = 2
		main.show_home()
		await _watch(str(stage.args.seats).split(","))
		return
	Config.data.play.speed = 2
	main.show_home()
	await stage._gather(["Ada", "Bo", "Cleo", "Dot"])
	guests = stage.guests
	for g in guests:
		g.sits = false
	await stage._sit_down("spades")
	guests[0].net.join(Online.code)
	await _table(func(): return Online.table.watching.size() == 1, "guest stands")
	await _shot("lobby")
	guests[0].net.tell({"t": "sit", "seat": 1})
	await _table(func(): return Online.table.players[1] != null, "guest sits")
	_chip(1)
	_expect(_top() is PersonSheet, "a taken seat shows the person")
	_top().close()
	_chip(3)
	await _shot("move")
	await _press("Move")
	await _table(func(): return Online.table.seat == 3, "host moves across from the guest")
	await _shot("partners")
	main.lobby._start.pressed.emit()
	await _table(func(): return main.game != null and main.game.caught_up(), "deal")
	_expect(not main.game.watching and main.game.people[2].name == "Bo", "the partner sits across the table")
	main.hud.plates[1].tapped.emit()
	await _shot("ask")
	await _press("Move")
	await _table(func(): return Online.promised(main.game.net.far(1)) == Online.me.id, "the move waits")
	_expect(Online.table.seat == 3, "nobody changes seats with cards in hand")
	await _shot("waits")
	Online.tell({"t": "stay"})
	main.hud._open_menu()
	await _press("Seats")
	await _shot("seats")
	await _press("Stand up")
	await _press("Stand up")
	await _table(func(): return main.game != null and main.game.watching and main.game.caught_up(), "watching")
	_expect(not _faces(), "a watcher sees no hands")
	_expect(main.hud.voice == null, "a watcher has no microphone")
	await _shot("watching")
	guests[1].net.join(Online.code)
	await _table(func(): return Online.table.watching.size() == 2, "a second watcher")
	guests[1].net.tell({"t": "sit", "seat": 3})
	await _table(func(): return Online.table.players[3] != null, "the seat they left is taken")
	guests[2].net.join(Online.code)
	await _table(func(): return Online.table.watching.size() == 2, "a third guest")
	guests[2].net.tell({"t": "sit", "seat": 0})
	await _table(func(): return Online.table.players[0] != null, "a third guest sits")
	main.hud._actions.get_child(0).pressed.emit()
	await _shot("busy")
	_top().close()
	for g in guests:
		g.playing = true
		g._on_fed()
	var open: int = Online.table.players.find(null)
	SeatMap.ask(open)
	await _shot("sit")
	await _press("Sit down")
	await _table(func(): return Online.promised(open) == Online.me.id or Online.table.seat == open, "the seat is promised")
	var wrong := 0
	var end := Time.get_ticks_msec() + 90000
	while Online.table.seat != open and Time.get_ticks_msec() < end:
		if main.game and main.game.watching and _faces() and main.game._trick.is_empty():
			wrong += 1
		await main.get_tree().process_frame
	_expect(Online.table.seat == open, "the watcher sits down with the next hand")
	_expect(wrong == 0, "no hand was shown while watching")
	await _table(func(): return main.game != null and not main.game.watching and main.game.caught_up(), "own cards")
	_expect(not main.game.hand(0).is_empty() and main.game.hand(0).all(func(id): return id < Match.BLANK), "the new seat gets its own cards")
	_expect(main.game.mismatches == 0, "the table matches the server")
	await _shot("seated")
	guests[1].playing = false
	guests[1].net.tell({"t": "stand"})
	await _table(func(): return Online.table.players[3] == null, "a player stands up")
	SeatMap.ask(3)
	await _press("Move")
	await _table(func(): return Online.promised(3) == Online.me.id, "a second move waits")
	end = Time.get_ticks_msec() + 60000
	while Online.table.seat != 3 and Time.get_ticks_msec() < end:
		if main.game and main.game.human:
			stage._human()
		elif Online.table.stage == "between" and Online.me.id not in Online.table.ready:
			main.game.proceed()
		await stage._wait(0.1)
	_expect(Online.table.seat == 3, "a player moves with the next hand")
	await _table(func(): return main.game != null and main.game.caught_up(), "the new deal")
	_expect(main.game.hand(0).size() == 13 and main.game.mismatches == 0, "the new seat is dealt in")
	await _shot("moved")
	print("SEATS faults=%d" % stage.faults)
