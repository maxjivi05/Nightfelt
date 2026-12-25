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
	if args.has("phone"):
		var check: Node = load("res://dev/phone.gd").new()
		check.set("main", main)
		check.set("args", args)
		add_child(check)
		await check.call("run")
		get_tree().quit()
		return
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
	if args.has("tour"):
		await _tour()
		get_tree().quit()
		return
	if args.has("deal"):
		await _dealt()
		get_tree().quit()
		return
	if args.has("idle"):
		await _idle()
		get_tree().quit()
		return
	if args.has("voice"):
		await _voices()
		get_tree().quit()
		return
	if args.has("seats"):
		await load("res://dev/seat_check.gd").new().run(self)
		get_tree().quit()
		return
	if args.has("online"):
		await _online()
		get_tree().quit()
		return
	var screen: String = args.get("screen", "home")
	if screen in ["home", "setup", "settings", "rules", "stats", "credits"]:
		main.show_home()
		main.home._goal = float(args.get("at", 0))
		main.home._at = main.home._goal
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
					c._licenses()
		await _wait(1.0)
		await _shot()
		get_tree().quit()
		return
	if args.has("overlaps"):
		await _overlaps()
		get_tree().quit()
		return
	if screen == "dice":
		await _dice()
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


func _dice() -> void:
	main.start("ten_thousand", 2, Games.defaults("ten_thousand"), null, false)
	await _wait(3.0)
	main.root.hide()
	var g: Match = main.game
	g.process_mode = Node.PROCESS_MODE_DISABLED
	for i in g.dice.size():
		g.dice[i].settle(i + 1, Vector3((i % 3 - 1) * 0.95, 0, (i / 3 - 0.5) * 1.0), i * 0.55)
	if args.has("tumble"):
		for i in g.dice.size():
			g.dice[i].transform = Transform3D(Basis.from_euler(Vector3(0.6 + i, i * 0.7, 0.4)), g.dice[i].position + Vector3.UP * 0.22)
	var world: World = main.world
	world.still()
	var target := Vector3(0, 0.1, 0.1)
	world.camera.look_at_from_position(target + Vector3(0, 0.82, 0.57) * float(args.get("near", 6.0)), target, Vector3.UP)
	await _wait(float(args.get("hold", 4)))
	await _shot()


func _overlaps() -> void:
	main.start("ten_thousand", 4, Games.defaults("ten_thousand"), null, true)
	var g: Match = main.game
	var worst := 9.0
	var close := 0
	var frames := 0
	var end := Time.get_ticks_msec() + int(args.overlaps) * 1000
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		for i in g.dice.size():
			for j in i:
				var d: float = g.dice[i].position.distance_to(g.dice[j].position)
				worst = minf(worst, d)
				if d < Dice3D.SIZE:
					close += 1
					if close % 6 == 1:
						print("CLOSE %d-%d %.2f %s %s %s" % [j, i, d, g.dice[i].position, g.dice[j].position, g.view.dice_state])
		frames += 1
	print("OVERLAPS frames=%d closest=%.2f pairs too close=%d" % [frames, worst, close])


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
	for kind in (str(args.resume).split(",") if args.resume != "1" else Games.ORDER):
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


const SHORT := {"blackbird": [4, {"target": 200}], "spades": [4, {"target": 200}], "hearts": [4, {"target": 50}], "euchre": [4, {"target": 5}], "rummy": [3, {"target": 100}], "shanghai": [5, {"deals": 2}], "ten_thousand": [3, {"target": 5000}]}
const Guest := preload("res://dev/guest.gd")

var guests: Array = []
var faults := 0


func _fault(text: String) -> void:
	faults += 1
	if faults < 20:
		print("FAULT ", text)


func _until(test: Callable, what: String, limit := 20.0) -> bool:
	var end := Time.get_ticks_msec() + limit * 1000.0
	while not test.call():
		if Time.get_ticks_msec() > end:
			_fault("timed out: " + what)
			return false
		await get_tree().process_frame
	return true


func _gather(names: Array) -> void:
	await Online.sign_up(names[0])
	for n in names.slice(1):
		var g := Guest.new(n.to_lower(), Online.base)
		add_child(g)
		await g.net.sign_up(n)
		guests.append(g)
	await _until(func(): return Online.online() and guests.all(func(g): return g.net.online()), "accounts")


func _sit_down(kind: String) -> void:
	await _sit(kind, SHORT[kind][0], Games.defaults(kind), 0, 0, 0)


func _sit(kind: String, seats: int, options: Dictionary, seat: int, count: int, limit := 60) -> bool:
	var why: String = await Online.create(kind, seats, options, limit)
	if why != "" or not await _until(func(): return not Online.table.is_empty(), "table"):
		return false
	if seat > 0:
		Online.tell({"t": "sit", "seat": seat})
	await _until(func(): return Online.table.seat == seat, "seat")
	for g in guests.slice(0, count):
		g.net.join(Online.code)
	return await _until(func(): return Online.table.players.filter(func(p): return p != null).size() == count + 1, "guests")


func _online() -> void:
	Config.data.play.speed = 2
	main.show_home()
	await _gather(["Ada", "Bo", "Cleo"])
	var pick := int(args.get("seat", -1))
	for kind in (str(args.online).split(",") if args.online != "1" else Games.ORDER):
		var seats: int = SHORT[kind][0]
		var options := Games.defaults(kind)
		options.merge(SHORT[kind][1], true)
		var seat: int = pick if pick >= 0 else (Games.ORDER.find(kind) + 1) % seats
		if not await _sit(kind, seats, options, seat, 2 if seats > 3 else 1):
			continue
		await _match(kind)
		Online.leave()
		for g in guests:
			g.quit()
		main._drop_table()
		main.show_home()
		await _wait(0.3)
	print("ONLINE faults=%d" % faults)


func _match(kind: String) -> void:
	main.lobby._start.pressed.emit()
	if not await _until(func(): return main.game != null and main.game.net != null, kind + " opens"):
		return
	var g: Match = main.game
	g.speed = float(args.get("rate", 30))
	var stats := {"hands": 0, "moves": 0, "checks": 0, "drops": 0, "cuts": 0, "reopened": 0}
	var count := func(): stats.hands += 1
	g.hand_finished.connect(count)
	var cut := -1
	var reopened := false
	var end := Time.get_ticks_msec() + int(args.get("limit", 240)) * 1000
	var done := -1
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		if g._dealing and not g.is_dice():
			if main.hud.plates.any(func(p): return p.left >= 0):
				_fault(kind + " counts down during the deal")
			if cut != stats.hands and stats.hands < 2 and args.get("drops", "2") != "0" and not g._packs.is_empty() and g._packs[0].size() > 1:
				cut = stats.hands
				stats.cuts += 1
				Online._room._lost(-1, Time.get_ticks_msec())
				await _until(func(): return Online.table_live(), kind + " rejoin in the deal")
				continue
		if stats.moves == 3 and not reopened and g.human:
			reopened = true
			var wrong := g.mismatches
			main._drop_table()
			main.show_home()
			Online._room._lost(-1, Time.get_ticks_msec())
			if not await _until(func(): return main.game != null and main.game.human, kind + " joined again mid-hand"):
				break
			g = main.game
			g.mismatches += wrong
			g.speed = float(args.get("rate", 30))
			g.hand_finished.connect(count)
			done = -1
			stats.reopened += 1
			await get_tree().process_frame
			await get_tree().process_frame
			if Online.left() < 50.0:
				_fault("%s has %.1f s left after joining again" % [kind, Online.left()])
			continue
		if not g._following and Online.feed.is_empty() and done != Online.seq and (g.human or g.engine.hand_over()) and Online.table_live():
			if not await _until(func(): return guests[0].public.has(Online.seq) or not Online.table_live(), kind + " guest state"):
				break
			if g._following or not Online.table_live():
				continue
			done = Online.seq
			stats.checks += 1
			_compare(kind, g)
			if g.engine.match_over():
				await _until(func(): return main.hud._next != null and is_instance_valid(main.hud._next) and main.hud._next.text == tr("Play again"), kind + " result")
				break
			if g.engine.hand_over():
				await _until(func(): return main.hud._next != null and is_instance_valid(main.hud._next) and not main.hud._next.disabled and main.hud._board.is_in_group("sheets"), kind + " board")
				if is_instance_valid(main.hud._next):
					main.hud._next.pressed.emit()
				continue
			stats.moves += 1
			if stats.moves % 9 == 5 and stats.drops < int(args.get("drops", 2)):
				stats.drops += 1
				Online._room._lost(-1, Time.get_ticks_msec())
				done = -1
				await _until(func(): return Online.table_live(), kind + " rejoin")
				await _until(func(): return g.human, kind + " turn after rejoin")
			await _play(g)
	print("MATCH %s seat=%d over=%s hands=%d moves=%d checks=%d mismatches=%d rejoins=%d cuts in the deal=%d opened mid-hand=%d scores=%s" % [kind, Online.table.get("seat", -1), g.engine.match_over(), stats.hands, stats.moves, stats.checks, g.mismatches, stats.drops, stats.cuts, stats.reopened, Guest.shared(g.engine.view(), Online.table.get("seat", 0), g.seats).scores])
	if not g.engine.match_over() or g.mismatches > 0:
		_fault(kind + " did not finish cleanly")


func _play(g: Match) -> void:
	for tries in 3:
		g.engine.think(0)
		while g.engine.thinking():
			await get_tree().process_frame
		var move := g.engine.thought()
		if not g.human:
			return
		if g.is_dice() and g.view.phase == "keep":
			g.selected.clear()
			for i in move.cards:
				g._tap_die(main.world.camera.unproject_position(g.dice[i].global_position))
			if not g.dice_ready():
				_fault("dice not ready after tapping %s, chose %s" % [move.cards, g.selected])
				g.submit(move)
				return
			continue
		if g.is_dice() and g.view.phase == "choose" and move.type == "keep":
			move = {"type": "roll", "a": 0, "cards": PackedInt32Array()}
		if not g.submit(move):
			_fault("move refused on screen %s in %s" % [move, g.view.phase])
		return


func _compare(kind: String, g: Match) -> void:
	var view := g.engine.view()
	var mine := Guest.shared(view, Online.table.seat, g.seats)
	var theirs: Dictionary = guests[0].public.get(Online.seq, {})
	for k in mine:
		if not theirs.is_empty() and str(mine[k]) != str(theirs[k]):
			_fault("%s seats disagree on %s: %s %s" % [kind, k, mine[k], theirs[k]])
	for p in main.hud.plates:
		if p.active and Online.table.stage == "play" and absf(p.left - minf(guests[0].net.left(), Online.table.get("limit", 60))) > 2.0:
			_fault("%s plate counts %d, other seat %.1f" % [kind, p.left, guests[0].net.left()])
		if not Games.INFO[kind].teams and p.score != Hud._number(view.scores[p.seat]):
			_fault("%s plate %d shows %s, engine %d" % [kind, p.seat, p.score, view.scores[p.seat]])
		if p.active != (view.turn == p.seat and not view.hand_over):
			_fault("%s plate %d active" % [kind, p.seat])
	if g.is_dice():
		for i in 6:
			if g.dice[i].value != view.dice[i] and view.phase in ["keep", "choose"]:
				_fault("die %d shows %d, engine %d" % [i, g.dice[i].value, view.dice[i]])
		return
	var seen := {}
	var place := func(ids: Array, where: String):
		for id in ids:
			if seen.has(id):
				_fault("%s card %d in %s and %s" % [kind, id, seen[id], where])
			seen[id] = where
			if not g.cards.has(id):
				_fault("%s card %d missing in %s" % [kind, id, where])
			elif not g.cards[id].visible and where != "discards":
				_fault("%s card %d hidden in %s" % [kind, id, where])
	for s in g.seats:
		place.call(g._hands[s], "hand %d" % s)
		if g._hands[s].size() != view.hands[s].size():
			_fault("%s hand %d has %d, engine %d" % [kind, s, g._hands[s].size(), view.hands[s].size()])
	var a := Array(view.hands[0])
	var b: Array = g._hands[0].duplicate()
	a.sort()
	b.sort()
	if a != b:
		_fault("%s own hand %s, engine %s" % [kind, b, a])
	place.call(g._trick.map(func(t): return t.card), "trick")
	place.call(g._nest, "nest")
	for m in g._melds:
		place.call(m.cards, "meld")
	if kind in ["rummy", "shanghai"]:
		place.call(g._discards, "discards")
		if g._discards != Array(view.discards):
			_fault("%s discards %s, engine %s" % [kind, g._discards, view.discards])
		if g._melds.map(func(m): return [m.owner, Array(m.cards)]) != view.melds.map(func(m): return [m.owner, Array(m.cards)]):
			_fault("%s melds differ" % kind)
	if g._trick.map(func(t): return [t.player, t.card]) != view.trick.map(func(t): return [t.player, t.card]):
		_fault("%s trick %s, engine %s" % [kind, g._trick, view.trick])
	if kind == "euchre" and g._up != view.up_card:
		_fault("%s up card %d, engine %d" % [kind, g._up, view.up_card])
	if g._stock != view.stock and g.is_melding():
		_fault("%s stock %d, engine %d" % [kind, g._stock, view.stock])
	for id in g.cards:
		if id >= Match.BLANK and g.cards[id].visible and not seen.has(id) and g.cards[id].in_hand:
			_fault("%s stray card %d" % [kind, id])


func _tour() -> void:
	for n in ["ada", "bo", "cleo", "dara"]:
		if FileAccess.file_exists("user://test_%s.json" % n):
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_%s.json" % n))
	Online._forget()
	main.show_home()
	await _wait(1.2)
	await _shot("home")
	Kit.open(FriendsSheet.new())
	await _wait(0.5)
	await _shot("name")
	main._clear_sheets()
	await _gather(["Ada", "Bo", "Cleopatra Jones", "Dara"])
	for g in guests:
		g.playing = false
		g.net.say({"t": "add", "code": Online.me.code})
	await _until(func(): return Online.asks.size() == 3, "requests")
	for i in 2:
		Online.say({"t": "accept", "id": guests[i].net.me.id})
	await _until(func(): return Online.friends.size() == 2, "friends")
	Kit.open(FriendsSheet.new())
	await _wait(0.6)
	await _shot("friends")
	main._clear_sheets()
	await _wait(0.3)
	main.home._goal = 1.0
	main.home._setup()
	await _wait(1.0)
	await _shot("setup")
	main._clear_sheets()
	Kit.open(RoomSheet.new("spades", 4, Games.defaults("spades")))
	await _wait(0.6)
	await _shot("room")
	await _sit("spades", 4, Games.defaults("spades"), 0, 1)
	await _wait(0.7)
	await _shot("lobby")
	Kit.open(FriendsSheet.new())
	await _wait(0.6)
	await _shot("invite")
	get_tree().get_nodes_in_group("sheets")[-1].close()
	Kit.open(PersonSheet.new(guests[0].net.me))
	await _wait(0.6)
	await _shot("person")
	get_tree().get_nodes_in_group("sheets")[-1].close()
	guests[1].net.join(Online.code)
	await _until(func(): return Online.player(2) != null, "third")
	main.lobby._start.pressed.emit()
	await _until(func(): return main.game != null, "table")
	await _until(func(): return main.game.caught_up(), "deal", 30.0)
	guests[0].net.tell({"t": "react", "r": 1})
	guests[1].net.tell({"t": "chat", "text": "Good luck everyone, may the best pair win"})
	await _wait(0.9)
	await _shot("table")
	guests[0].playing = true
	guests[0]._on_fed()
	guests[1].playing = true
	guests[1]._on_fed()
	await _until(func(): return main.game.human, "own bid", 40.0)
	await _wait(0.6)
	await _shot("bid")
	_human()
	await _until(func(): return main.game.view.phase == "play" and main.game.human, "own turn", 40.0)
	guests[2].net.say({"t": "add", "code": guests[0].net.me.code})
	await _wait(0.6)
	Online.tell({"t": "react", "r": 8})
	await _wait(0.6)
	await _shot("turn")
	for t in [[0, "Two nil bids? Brave"], [-1, "Watch and learn"], [1, "I have never been so sure of anything in my life, partner. Lead a low diamond next and trust me"], [-1, "Deal"], [0, "Ha"]]:
		(Online if t[0] < 0 else guests[t[0]].net).tell({"t": "chat", "text": t[1]})
		await _wait(0.15)
	main.hud._chat.pressed.emit()
	await _wait(0.8)
	await _shot("chat")
	main._clear_sheets()
	Kit.open(ReactSheet.new())
	await _wait(0.6)
	await _shot("react")
	main._clear_sheets()
	main.hud.voice.source = Guest.speech()
	main.hud._mic.pressed.emit()
	main.hud.plates[1].tapped.emit()
	await _wait(0.6)
	await _shot("seat")
	get_tree().get_nodes_in_group("sheets")[-1]._report()
	await _wait(0.6)
	await _shot("report")
	main._clear_sheets()
	main._on_invited({"from": {"id": "x", "nick": "Cleopatra Jones"}, "room": "ACDEF", "kind": "ten_thousand"})
	main.hud._on_link(false)
	main.hud._mic.pressed.emit()
	main.hud.plates[1].talking = true
	await _wait(0.6)
	await _shot("banner")
	main.hud._on_link(true)
	for b in get_tree().get_nodes_in_group("banner"):
		b.queue_free()
	main.game.speed = 20.0
	var over := [false]
	main.game.hand_finished.connect(func(): over[0] = true)
	while not over[0]:
		await get_tree().process_frame
		if main.game.human:
			await _play(main.game)
	await _wait(1.4)
	await _shot("board")
	Online.leave()
	main._drop_table()
	main.show_home()
	Online.block(guests[1].net.me.id, true)
	await _wait(0.5)
	var f := FriendsSheet.new()
	f._show_blocked = true
	Kit.open(f)
	await _wait(0.6)
	f._scroll.scroll_vertical = 9999
	await _wait(0.1)
	await _shot("blocked")
	f._erase()
	await _wait(0.5)
	await _shot("confirm")


func _expect(ok: bool, what: String) -> void:
	print("ok   " if ok else "FAIL ", what)
	faults += 0 if ok else 1


func _voices() -> void:
	main.show_home()
	await _gather(["Ada", "Bo"])
	var bo: Node = guests[0]
	bo.playing = false
	if not await _sit("hearts", 4, Games.defaults("hearts"), 2, 1):
		return
	main.lobby._start.pressed.emit()
	await _until(func(): return main.hud != null and main.hud.voice != null, "table")
	await _until(func(): return main.game.caught_up(), "deal", 30.0)
	await _wait(1.0)
	var voice: Voice = main.hud.voice
	voice.source = Guest.speech()
	var here := []
	var there := []
	var turns := []
	Online.voice_packet.connect(func(seat, _bytes): here.append(seat))
	bo.net.voice_packet.connect(func(seat, _bytes): there.append(seat))
	voice.talking.connect(func(seat, on): turns.append([seat, on]))
	var seat: int = Online.near(bo.net.table.seat)
	voice.set_player_volume(seat, 0.0)
	var his: Voice = bo.talk()
	await _wait(1.0)
	_expect(not voice.on and not his.on and here.is_empty() and there.is_empty(), "off by default, nothing sent")
	main.hud._mic.pressed.emit()
	voice.set_mic_muted(true)
	await _wait(0.5)
	bo.net._room.send_bytes(PackedByteArray([0x50, 0, 0]))
	await _wait(0.6)
	_expect(voice.on and here.is_empty(), "server drops packets from a player with voice off")
	var levels := []
	his.set_on(true)
	for second in 3:
		await _wait(1.0)
		levels.append([here.size(), his.is_live(), snappedf(his.get_level(), 0.01), voice.get_player_volume(seat)])
	print("packets from seat %d in 3 s: %d %s" % [seat, here.size(), levels])
	_expect(here.size() > 25 and here.all(func(s): return s == seat), "packets arrive with the right seat")
	_expect([seat, true] in turns and main.hud.plates[seat].talking, "plate shows who is talking")
	_expect(there.is_empty(), "nothing is sent while the microphone is muted")
	Online.mute(bo.net.me.id, true)
	await _wait(0.5)
	here.clear()
	await _wait(1.0)
	_expect(here.is_empty() and voice.is_player_muted(seat) and not main.hud.plates[seat].talking, "a muted player is not heard")
	Online.mute(bo.net.me.id, false)
	await _wait(1.0)
	_expect(not here.is_empty() and not voice.is_player_muted(seat), "unmuting brings them back")
	Online._room._lost(-1, Time.get_ticks_msec())
	await _until(func(): return Online.table_live(), "voice rejoin")
	await _wait(0.3)
	here.clear()
	await _wait(1.0)
	_expect(not here.is_empty(), "voice returns after a dropped connection")
	Online.block(bo.net.me.id, true)
	await _wait(0.6)
	here.clear()
	await _wait(1.0)
	_expect(here.is_empty() and voice.is_player_muted(seat), "a blocked player is not heard")
	Online.block(bo.net.me.id, false)
	await _wait(0.5)
	his.set_on(false)
	await _wait(0.5)
	his.source = AudioStreamWAV.new()
	his.set_mic_muted(true)
	his.set_on(true)
	his.set_player_volume(bo.net.near(Online.table.seat), 0.0)
	there.clear()
	voice.set_mic_muted(false)
	await _wait(3.0)
	print("packets to the other player in 3 s: %d" % there.size())
	_expect(there.size() > 25 and there.all(func(s): return s == bo.net.near(Online.table.seat)), "own voice reaches the other player")
	voice.set_on(false)
	await _wait(0.5)
	there.clear()
	await _wait(1.0)
	_expect(there.is_empty() and not Online.send_voice(PackedByteArray([0x50, 0, 0])), "nothing is sent after voice is turned off")
	voice.set_player_volume(seat, 1.5)
	his.detach()
	bo.quit()
	await _until(func(): return Online.player(seat) == null, "seat empties")
	await _wait(0.1)
	_expect(voice.get_player_volume(seat) == 1.0, "a new occupant starts with fresh voice settings")
	main.leave()
	await _wait(0.3)
	_expect(not Online.at_table() and AudioServer.get_bus_index("Microphone") < 0 and AudioServer.get_bus_effect_count(AudioServer.get_bus_index(Voice.HEARD)) == 0 and Sound._talkers.is_empty(), "leaving closes voice")
	print("VOICE faults=%d" % faults)


func _idle() -> void:
	main.show_home()
	await _gather(["Ada", "Bo"])
	var bo: Node = guests[0]
	bo.net.say({"t": "add", "code": Online.me.code})
	await _until(func(): return Online.asks.size() == 1, "request")
	Online.say({"t": "accept", "id": bo.net.me.id})
	await _until(func(): return Online.is_friend(bo.net.me.id), "friend")
	if not await _sit("hearts", 4, Games.defaults("hearts"), 0, 1, 15):
		return
	main.lobby._start.pressed.emit()
	await _until(func(): return main.game != null and main.game.human, "own turn", 30.0)
	_expect(Online.last_room() == Online.code, "table is remembered for a rejoin")
	await _until(func(): return Online.player(0).away, "turn runs out", 100.0)
	await _wait(0.6)
	_expect(main.hud._actions != null and not main.game.human, "a way back is offered after the turn runs out")
	if DisplayServer.get_name() != "headless":
		await _shot("away")
	main.hud._actions.get_child(0).pressed.emit()
	await _until(func(): return not Online.player(0).away, "back")
	await _until(func(): return main.game.human, "own turn again", 60.0)
	_expect(main.hud._message != null, "turn prompt is shown again")
	bo.net.join("AAAAA")
	await _until(func(): return bo.refused == 1, "unknown code refused")
	await bo.net.create("rummy", 3, Games.defaults("rummy"))
	await _until(func(): return not bo.net.table.is_empty(), "second table")
	bo.net.invite(Online.me.id)
	await _until(func(): return not get_tree().get_nodes_in_group("banner").is_empty(), "banner")
	var row: Node = get_tree().get_nodes_in_group("banner")[0].get_child(0)
	row.get_child(1).pressed.emit()
	await _until(func(): return is_instance_valid(main.lobby) and Online.table.get("kind", "") == "rummy", "joined from the banner")
	_expect(main.game == null and Online.code == bo.net.code and Online.watching(), "invite leads from one table to the next")
	await _wait(0.4)
	SeatMap.ask(2)
	await _until(func(): return Online.table.seat == 2, "the invited player picks a seat")
	bo.net.tell({"t": "remove", "id": Online.me.id})
	await _until(func(): return not Online.at_table(), "removed by the host")
	await _wait(0.4)
	_expect(is_instance_valid(main.home) and get_tree().get_nodes_in_group("sheets").is_empty(), "removal returns home")
	_expect(Online.last_room() == "", "no rejoin after removal")
	Online.delete_account()
	await _until(func(): return not Online.known(), "account deleted")
	_expect(not FileAccess.file_exists(Online.path), "account file is gone")
	print("IDLE faults=%d" % faults)


func _dealt() -> void:
	var seen := DisplayServer.get_name() != "headless"
	main.show_home()
	await _gather(["Ada", "Bo"])
	for kind in str(args.deal).split(","):
		if not await _sit(kind, SHORT[kind][0], Games.defaults(kind), 0, 1):
			return
		var began := [0]
		var mark := func():
			if began[0] == 0:
				began[0] = Time.get_ticks_msec()
		Online.fed.connect(mark)
		main.lobby._start.pressed.emit()
		await _until(func(): return main.game != null and main.game._dealing, "deal")
		var g: Match = main.game
		g.speed = 1.0
		await _until(func(): return not g._packs.is_empty() and g._packs[1].size() > 2, "packs")
		_expect(main.hud.plates.all(func(p): return p.left < 0), "%s no countdown during the deal" % kind)
		if seen:
			await _shot("%s_deal" % kind)
		await _until(func(): return g.human, "own turn", 60.0)
		await get_tree().process_frame
		await get_tree().process_frame
		var spent: float = (Time.get_ticks_msec() - began[0]) / 1000.0
		print("%s own turn after %.1f s, plate shows %d, other seat counts %.1f" % [kind, spent, main.hud.plates[0].left, guests[0].net.left()])
		_expect(absf(main.hud.plates[0].left - guests[0].net.left()) <= 1.5, "%s countdown matches the server clock" % kind)
		_compare(kind, g)
		if seen:
			await _wait(0.7)
			await _shot("%s_first" % kind)
		g.speed = 30.0
		while not g.engine.hand_over():
			await get_tree().process_frame
			if g.human and not g._following:
				await _play(g)
		await _until(func(): return is_instance_valid(main.hud._next) and not main.hud._next.disabled, "board")
		g.speed = 1.0
		main.hud._next.pressed.emit()
		await _until(func(): return g._dealing, "second deal")
		await _until(func(): return g._deck.size() > 0, "second deck")
		await _wait(1.0)
		if seen:
			await _shot("%s_shuffle" % kind)
		await _until(func(): return g._packs[0].size() > 2, "second packs")
		if seen:
			await _shot("%s_again" % kind)
		Online._room._lost(-1, Time.get_ticks_msec())
		await _until(func(): return Online.table_live(), "rejoin")
		await _until(func(): return g.caught_up() and g.human, "turn after rejoin", 60.0)
		await _wait(0.8)
		_compare(kind, g)
		if seen:
			await _shot("%s_second" % kind)
		Online.fed.disconnect(mark)
		main.leave()
		guests[0].quit()
		await _wait(0.4)
	print("DEAL faults=%d" % faults)
