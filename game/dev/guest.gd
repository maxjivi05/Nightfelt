extends Node

var net: Node
var engine: CardEngine
var public := {}
var playing := true
var sits := true
var eager := true
var pace := 0.0
var refused := 0
var _busy := false


static func shared(view: Dictionary, seat: int, seats: int) -> Dictionary:
	var real := func(p): return p if p < 0 else (p + seat) % seats
	var turned := func(list: Array) -> Array:
		if list.size() != seats:
			return list
		var out := []
		for i in seats:
			out.append(list[posmod(i - seat, seats)])
		return out
	var out := {}
	for k in ["phase", "trump", "contract", "alone_side", "hand_no", "up_card", "stock", "turn_points", "hand_over", "match_over", "contract_text"]:
		out[k] = view.get(k)
	for k in ["turn", "dealer", "contract_player", "alone", "leader"]:
		out[k] = real.call(view[k])
	for k in ["scores", "hand_scores", "bids", "tricks", "bags", "buys_left"]:
		out[k] = turned.call(Array(view[k]))
	out.sizes = turned.call(view.hands.map(func(h): return h.size()))
	out.trick = view.trick.map(func(t): return [real.call(t.player), t.card])
	out.melds = view.melds.map(func(m): return [real.call(m.owner), Array(m.cards)])
	var winners := Array(view.winners).map(real)
	winners.sort()
	out.winners = winners
	for k in ["discards", "dice", "dice_state"]:
		out[k] = Array(view[k])
	return out


func _init(account: String, base: String) -> void:
	net = load("res://net/online.gd").new()
	net.path = "user://test_%s.json" % account
	net.base = base
	add_child(net)
	net.seated.connect(_on_seated)
	net.fed.connect(_on_fed)
	net.refused.connect(func(_why): refused += 1)


func _on_seated() -> void:
	if sits and net.watching() and net.table.stage == "lobby" and null in net.table.players:
		net.tell({"t": "sit", "seat": net.table.players.find(null)})
	if playing and eager and net.table.stage == "between" and net.me.id not in net.table.ready:
		net.tell({"t": "next"})


func _on_fed() -> void:
	if engine == null:
		engine = CardEngine.new()
		engine.setup(net.table.kind, net.table.seats, net.table.options)
	for item in net.feed:
		if not engine.load_seat(Marshalls.base64_to_raw(item.state), net.home()):
			push_error("guest state refused")
		public[item.seq] = shared(engine.view(), net.home(), net.table.seats)
	net.feed.clear()
	if _busy or not playing:
		return
	_busy = true
	while engine and engine.turn() == 0 and not net.watching() and not engine.hand_over():
		var at: int = net.seq
		engine.think(0)
		while engine and engine.thinking():
			await get_tree().process_frame
		if engine == null:
			break
		var move := engine.thought()
		if pace > 0.0:
			await get_tree().create_timer(pace).timeout
		if at != net.seq:
			continue
		net.move(move)
		while at == net.seq and net.at_table():
			await get_tree().process_frame
		if not net.at_table():
			break
	_busy = false


func talk() -> Voice:
	var voice := Voice.new()
	voice.source = speech()
	add_child(voice)
	voice.attach(net)
	voice.seat = 0
	return voice


static func speech() -> AudioStreamWAV:
	var rate := 44100
	var data := PackedByteArray()
	data.resize(rate * 4)
	var phase := 0.0
	for i in rate * 2:
		var t := float(i) / rate
		phase += (130.0 + 20.0 * sin(t * 5.0)) / rate
		var wave := 0.0
		for h in range(1, 12):
			wave += sin(TAU * phase * h) / (1.0 + absf(h * 130.0 - 700.0) / 200.0)
		data.encode_s16(i * 2, int(clampf(wave * 0.12 * maxf(0.0, sin(TAU * t * 2.5)), -1.0, 1.0) * 32767))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = data
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = rate * 2
	return wav


func quit() -> void:
	net.leave()
	engine = null
	public = {}
