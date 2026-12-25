extends Node

signal changed
signal seated
signal moved
signal denied(why: String)
signal fed
signal chatted(line: Dictionary)
signal reacted(seat: int, which: int)
signal invited(invite: Dictionary)
signal invite_sent(id: String, how: String)
signal called(room: String, invite: Dictionary)
signal refused(why: String)
signal complained(why: String, on: String)
signal reported
signal linked(on: bool)
signal voice_packet(seat: int, bytes: PackedByteArray)

const SETTING := "nightfelt/online/server"
const REACTIONS := ["smile", "laugh", "wink", "cool", "shock", "sad", "angry", "sleepy", "heart", "thumb", "flame", "crown"]
const CODE := 5
const LETTERS := "ACDEFGHJKMNPQRTUVWXY34679"
const NICK := 18
const LINE := 200
const CALL_WAIT := 12.0

var base := ""
var path := "user://account.json"
var me := {}
var quiet := false
var friends: Array = []
var asks: Array = []
var blocked: Array = []
var invites: Array = []
var code := ""
var table := {}
var feed: Array = []
var seq := -1
var deadline := 0
var chat: Array = []
var unread := 0
var muted := {}
var voice_on := false
var _line: Wire
var _room: Wire
var _old: Array[Wire] = []
var _sent := {}
var _count := 0
var _last := {}
var _seen := {}
var _failed := 0
var _saved := 0
var _push: Object
var _device := ""
var _greeted := false
var _befriending := false
var _insisting := false
var _call := ""
var _vantage := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if base == "":
		base = str(ProjectSettings.get_setting(SETTING, ""))
		if OS.is_debug_build():
			for a in OS.get_cmdline_user_args():
				if a.begins_with("server="):
					base = a.substr(7)
				elif a.begins_with("account="):
					path = "user://test_%s.json" % a.substr(8).validate_filename()
	if not available():
		return
	if FileAccess.file_exists(path):
		var known = JSON.parse_string(FileAccess.get_file_as_string(path))
		if known is Dictionary and known.has("secret"):
			me = known
	_connect_me()
	if Engine.has_singleton("InvitePush"):
		_push = Engine.get_singleton("InvitePush")
		_push.connect("answered", _on_answered)
		_push.connect("token", _on_device)
		_push.connect("opened", _on_opened)
		_on_opened()


func available() -> bool:
	return base != ""


func known() -> bool:
	return not me.is_empty()


func online() -> bool:
	return _line != null and _line.live


func at_table() -> bool:
	return _room != null


func table_live() -> bool:
	return _room != null and _room.live


func _bearer() -> String:
	return "%s.%s" % [me.id, me.secret]


func _open(route: String) -> Wire:
	return Wire.new(base.replace("http", "ws") + route, _bearer())


func _connect_me() -> void:
	if not known() or (_line and _line.wanted):
		return
	_greeted = false
	_line = _open("/v1/me")
	_line.opened.connect(func(): _greeted = false)
	_line.told.connect(_on_me)
	_line.shut.connect(_on_me_shut)


func _process(_delta: float) -> void:
	if _line:
		_line.poll()
	if _room:
		_room.poll()
	for w in _old:
		w.poll()
	_old = _old.filter(func(w): return not w.gone())


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		if _line:
			_line.close()
			_old.append(_line)
			_line.poll()
			_line = null
			changed.emit()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_connect_me()
		if _room:
			_room.nudge()


func _save() -> bool:
	return Config.store_whole(path, JSON.stringify(me))


func _forget() -> void:
	_device = ""
	if alerts():
		_push.stop()
	me = {}
	friends = []
	asks = []
	blocked = []
	invites = []
	if _line:
		_line.close()
		_line = null
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	changed.emit()


func _ask(method: int, route: String, body = null) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 12.0
	add_child(http)
	var headers := PackedStringArray(["Content-Type: application/json"])
	if known():
		headers.append("Authorization: Bearer " + _bearer())
	var out := {"code": 0, "data": {}}
	if http.request(base + route, headers, method, JSON.stringify(body) if body != null else "") == OK:
		var r: Array = await http.request_completed
		if r[0] == HTTPRequest.RESULT_SUCCESS:
			out.code = r[1]
			var data = JSON.parse_string(r[3].get_string_from_utf8())
			if data is Dictionary:
				out.data = data
	http.queue_free()
	return out


func sign_up(nick: String) -> String:
	if known():
		return ""
	var r := await _ask(HTTPClient.METHOD_POST, "/v1/account", {"nick": nick})
	if r.code != 200 or not r.data.has("secret"):
		return "slow" if r.code == 429 else "offline"
	me = r.data
	_save()
	_connect_me()
	changed.emit()
	return ""


func create(kind: String, seats: int, options: Dictionary, limit := 60) -> String:
	var r := await _ask(HTTPClient.METHOD_POST, "/v1/rooms", {"kind": kind, "seats": seats, "options": options, "limit": limit})
	if r.code != 200 or not r.data.has("code"):
		return "offline" if r.code == 0 else "options"
	join(r.data.code)
	return ""


func join(wanted: String) -> void:
	leave()
	code = wanted.to_upper()
	_room = _open("/v1/rooms/%s?pick=1" % code)
	_room.opened.connect(func():
		if voice_on:
			tell({"t": "voice", "on": true})
		for id in muted:
			tell({"t": "mute", "id": id, "on": true})
		linked.emit(true))
	_room.told.connect(_on_table)
	_room.heard.connect(func(bytes: PackedByteArray):
		if bytes.size() > 1 and table.has("seat"):
			voice_packet.emit(near(bytes[0]), bytes.slice(1)))
	_room.shut.connect(_on_room_shut)


func leave() -> void:
	if _room == null:
		return
	_room.send({"t": "leave"})
	_drop_room()


func _drop_room() -> void:
	if _room:
		for s in [_room.told, _room.heard, _room.shut, _room.opened]:
			for c in s.get_connections():
				s.disconnect(c.callable)
		_room.close()
		_old.append(_room)
	_room = null
	code = ""
	table = {}
	_vantage = 0
	feed = []
	seq = -1
	deadline = 0
	chat = []
	unread = 0
	muted = {}
	voice_on = false
	_sent = {}
	if me.has("room"):
		leave_last()


func last_room() -> String:
	var r = me.get("room")
	return r.code if r is Dictionary and Time.get_unix_time_from_system() - float(r.at) < 3600.0 else ""


func leave_last() -> void:
	me.erase("room")
	_save()


func home() -> int:
	return _vantage


func watching() -> bool:
	return not table.is_empty() and table.seat < 0


func waits_for(seat: int) -> bool:
	var known: int = table.seat if table.seat >= 0 else table.seen
	return table.stage == "play" and table.kind != "ten_thousand" and known >= 0 and known != seat


func promised(seat: int) -> String:
	for id in table.moves:
		if table.moves[id] == seat:
			return id
	return ""


func near(seat: int) -> int:
	return posmod(seat - _vantage, int(table.seats)) if seat >= 0 else -1


func far(seat: int) -> int:
	return (seat + _vantage) % int(table.seats)


func player(seat: int):
	return table.players[far(seat)] if not table.is_empty() else null


func seat_name(seat: int) -> String:
	return sitter(far(seat))


func sitter(seat: int) -> String:
	var p = table.players[seat]
	return p.nick if p else Games.PEOPLE[(code.hash() + seat) % Games.PEOPLE.size()][0]


func host_name() -> String:
	return nick_of(table.get("host", ""))


func hosting() -> bool:
	return known() and table.get("host", "") == me.id


func left() -> float:
	return maxf(0.0, (deadline - Time.get_ticks_msec()) / 1000.0) if deadline > 0 else -1.0


func is_friend(id: String) -> bool:
	return friends.any(func(f): return f.id == id)


func is_blocked(id: String) -> bool:
	var waiting: Array = me.get("blocks", []).filter(func(b): return b.id == id)
	return waiting[-1].on if not waiting.is_empty() else _block_saved(id)


func _block_saved(id: String) -> bool:
	return blocked.any(func(b): return b.id == id)


func is_muted(id: String) -> bool:
	return muted.has(id)


func say(message: Dictionary) -> bool:
	_last = message
	if _line == null or not _line.send(message):
		return false
	if message.t in ["add", "accept"]:
		_befriending = true
	return true


func alerts() -> bool:
	return _push != null and _push.available()


func alerts_on() -> bool:
	return alerts() and not quiet and _push.allowed()


func set_alerts(on: bool) -> bool:
	if not say({"t": "quiet", "on": not on}):
		return false
	quiet = not on
	if on:
		_insisting = true
		_ask_alerts()
	else:
		_device = ""
		_line.send({"t": "push", "device": ""})
		_push.stop()
	return true


func suggest_alerts() -> void:
	if not alerts() or quiet or _push.allowed() or me.has("asked"):
		return
	_ask_alerts()


func _ask_alerts() -> void:
	me.asked = true
	_save()
	_push.ask()


func _on_answered(yes: bool) -> void:
	if yes and not quiet:
		_push.fetch()
	elif _insisting:
		_push.settings()
	_insisting = false
	changed.emit()


func _on_device(device: String) -> void:
	_device = device
	_send_device()


func _send_device() -> void:
	if online() and _greeted and _device != "" and alerts_on():
		_line.send({"t": "push", "device": _device})


func _greet() -> void:
	_greeted = true
	if not alerts():
		return
	if not alerts_on():
		_line.send({"t": "push", "device": ""})
	elif _device == "":
		_push.fetch()
	else:
		_send_device()


func _on_opened() -> void:
	var room: String = _push.take_room()
	if room == "" or not known():
		return
	_call = room
	if _greeted and online():
		_answer_call()
		return
	await get_tree().create_timer(CALL_WAIT).timeout
	if _call == room:
		_call = ""
		Kit.toast(explain("offline"))


func _answer_call() -> void:
	var room := _call
	_call = ""
	_seen[room] = true
	var found := invites.filter(func(i): return i.room == room)
	called.emit(room, found[0] if not found.is_empty() else {})


func tell(message: Dictionary) -> bool:
	if _room == null:
		return false
	if message.t != "move":
		_count += 1
		message.seq = _count
	_sent["%s:%d" % [message.t, message.seq]] = message
	if _sent.size() > 40:
		_sent.erase(_sent.keys()[0])
	return _room.send(message)


func move(what: Dictionary) -> bool:
	return tell({"t": "move", "seq": seq, "type": what.type, "a": int(what.get("a", 0)), "cards": Array(what.get("cards", []))})


func mute(id: String, on: bool) -> void:
	if on:
		muted[id] = true
	else:
		muted.erase(id)
	tell({"t": "mute", "id": id, "on": on})
	seated.emit()


func block(id: String, on: bool) -> void:
	me.get_or_add("blocks", []).append({"id": id, "on": on})
	_save()
	if me.blocks.size() == 1:
		_send_block()
	changed.emit()
	if at_table():
		tell({"t": "hide", "id": id, "on": on})


func _send_block() -> void:
	var waiting: Array = me.get("blocks", [])
	if not waiting.is_empty() and _greeted and online():
		_line.send({"t": "block" if waiting[0].on else "unblock", "id": waiting[0].id})


func _next_block() -> void:
	me.blocks.pop_front()
	if me.blocks.is_empty():
		me.erase("blocks")
	_save()
	_send_block()


func _check_block() -> void:
	var waiting: Array = me.get("blocks", [])
	if not waiting.is_empty() and _block_saved(waiting[0].id) == waiting[0].on:
		_next_block()


func invite(id: String) -> void:
	if say({"t": "invite", "id": id, "room": code}):
		return
	invite_sent.emit(id, "away")


func dismiss(room: String) -> void:
	invites = invites.filter(func(i): return i.room != room)
	say({"t": "dismiss", "room": room})


func set_voice(on: bool) -> void:
	voice_on = on
	tell({"t": "voice", "on": on})


func send_voice(bytes: PackedByteArray) -> bool:
	return voice_on and _room != null and _room.send_bytes(bytes)


func explain(why: String, on := "") -> String:
	if why == "full" and on in ["add", "accept", "block"]:
		return tr("That list is full")
	match why:
		"offline":
			return tr("Can't reach the server")
		"slow":
			return tr("Too many tries. Wait a moment")
		"missing", "room":
			return tr("That table is closed")
		"removed":
			return tr("The host removed you from the table")
		"full":
			return tr("That table is full")
		"started":
			return tr("That game has already started")
		"elsewhere":
			return tr("You joined from another device")
		"taken":
			return tr("Someone has that seat")
		"nobody":
			return tr("Someone needs to sit down first")
		"unknown":
			return tr("Nobody has that code")
		"self":
			return tr("That's your own code")
		"already":
			return tr("You're already friends")
		"blocked":
			return tr("You blocked that player")
		"rude", "empty":
			return tr("Pick another nickname")
	return tr("That didn't work")


func share(text: String) -> void:
	if not Engine.has_singleton("AndroidRuntime"):
		DisplayServer.clipboard_set(text)
		Kit.toast(tr("Copied"))
		return
	var kind = JavaClassWrapper.wrap("android.content.Intent")
	var intent = kind.Intent()
	intent.setAction(kind.ACTION_SEND)
	intent.putExtra(kind.EXTRA_TEXT, text)
	intent.setType("text/plain")
	Engine.get_singleton("AndroidRuntime").getActivity().startActivity(intent)


func delete_account() -> bool:
	if not online():
		return false
	leave()
	return say({"t": "delete"})


func _on_me(m: Dictionary) -> void:
	_failed = 0
	match m.t:
		"me":
			if m.me.nick != me.get("nick") or m.me.code != me.get("code"):
				me.merge(m.me, true)
				_save()
			quiet = m.quiet
			friends = m.friends
			friends.sort_custom(func(a, b): return a.nick.naturalnocasecmp_to(b.nick) < 0 if a.online == b.online else a.online)
			asks = m.asks
			blocked = m.blocked
			invites = m.invites
			if not _greeted:
				_greet()
				_send_block()
			else:
				_check_block()
			changed.emit()
			if _befriending:
				_befriending = false
				suggest_alerts()
			if _call != "":
				_answer_call()
			for i in invites:
				if not _seen.has(i.room):
					_seen[i.room] = true
					invited.emit(i)
		"presence":
			for f in friends:
				if f.id == m.id:
					f.online = m.online
					f.nick = m.nick
			changed.emit()
		"invite":
			_seen[m.invite.room] = true
			invites = invites.filter(func(i): return i.room != m.invite.room)
			invites.append(m.invite)
			invited.emit(m.invite)
		"invited":
			invite_sent.emit(m.id, m.how)
		"error":
			if m.why == "slow":
				var again := _last
				get_tree().create_timer(1.0).timeout.connect(func():
					if _line and _last == again:
						_line.send(again)
					_send_block())
			else:
				_befriending = false
				if m.get("on", "") in ["block", "unblock"] and me.has("blocks"):
					_next_block()
				complained.emit(m.why, str(m.get("on", "")))


func _on_me_shut(shut_code: int, was_live: bool) -> void:
	if shut_code == 4002:
		_forget()
		return
	changed.emit()
	if was_live or not known():
		return
	_failed += 1
	if _failed % 3 == 2 and (await _ask(HTTPClient.METHOD_GET, "/v1/me")).code == 401:
		leave()
		_forget()


func _on_table(m: Dictionary) -> void:
	match m.t:
		"table":
			for k in ["seat", "seats", "seen"]:
				m[k] = int(m[k])
			for id in m.moves:
				m.moves[id] = int(m.moves[id])
			for k in m.options:
				m.options[k] = int(m.options[k])
			var turned: bool = not table.is_empty() and table.seat != m.seat
			table = m
			if m.seat >= 0:
				_vantage = m.seat
			if turned:
				feed = []
				if m.stage != "lobby":
					moved.emit()
			deadline = Time.get_ticks_msec() + int(m.due) if int(m.due) > 0 else 0
			var now := Time.get_ticks_msec()
			if not me.has("room") or me.room.code != code or now - _saved > 120_000:
				_saved = now
				me.room = {"code": code, "at": Time.get_unix_time_from_system()}
				_save()
			seated.emit()
		"steps":
			var first: int = int(m.seq) - m.steps.size() + 1
			for i in m.steps.size():
				feed.append({"seq": first + i, "state": m.steps[i].s, "events": m.steps[i].e})
			seq = int(m.seq)
			deadline = Time.get_ticks_msec() + int(m.due) if int(m.due) > 0 else 0
			fed.emit()
		"sync":
			feed = [{"seq": int(m.seq), "state": m.state}]
			seq = int(m.seq)
			fed.emit()
		"chat":
			var line := {"id": m.id, "nick": nick_of(m.id), "seat": near(int(m.seat)), "text": m.text, "mine": m.id == me.id}
			chat.append(line)
			chat = chat.slice(-100)
			if not line.mine:
				unread += 1
			chatted.emit(line)
		"react":
			reacted.emit(near(int(m.seat)), int(m.r))
		"reported":
			reported.emit()
		"denied":
			denied.emit(m.why)
		"error":
			if m.why != "slow":
				_refuse(m.why)
				return
			var again = _sent.get("%s:%d" % [m.on, int(m.seq)])
			if again and m.on != "react":
				var room := _room
				get_tree().create_timer(0.6).timeout.connect(func():
					if _room == room and (again.t != "move" or again.seq == seq):
						_room.send(again))


func nick_of(id: String) -> String:
	for p in table.get("players", []) + table.get("watching", []):
		if p and p.id == id:
			return p.nick
	return ""


func _refuse(why: String) -> void:
	_drop_room()
	refused.emit(why)


func _on_room_shut(shut_code: int, was_live: bool) -> void:
	if shut_code == 4001:
		_refuse("elsewhere")
	elif shut_code == 4003:
		_refuse("removed")
	elif shut_code == 1000 or shut_code == 4000:
		_refuse("missing")
	elif was_live:
		linked.emit(false)
