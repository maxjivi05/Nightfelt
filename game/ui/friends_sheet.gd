class_name FriendsSheet
extends Sheet

var _lists: VBoxContainer
var _show_blocked := false
var _told := {}
var _adding := false


func _init() -> void:
	super(tr("Friends"), 940)


func _ready() -> void:
	super()
	if Online.known():
		_build()
		return
	var form := NameForm.new()
	form.done.connect(func():
		form.queue_free()
		_build())
	body.add_child(form)


func _build() -> void:
	if not Online.at_table():
		_mine()
	var add := Kit.option(tr("Add a friend"))
	var r := Kit.row(16)
	var code := Kit.field(tr("Friend code"), 12)
	var go := Kit.button(tr("Add"))
	var send := func():
		if code.text.strip_edges() == "":
			return
		if Online.say({"t": "add", "code": code.text}):
			code.clear()
			_adding = true
		else:
			Kit.toast(Online.explain("offline"))
	code.text_submitted.connect(func(_t): send.call())
	go.pressed.connect(send)
	r.add_child(code)
	r.add_child(go)
	add.add_child(r)
	body.add_child(add)
	_lists = Kit.column(16)
	body.add_child(_lists)
	Online.changed.connect(_update)
	Online.seated.connect(_update)
	Online.complained.connect(func(why, on):
		_adding = false
		Kit.toast(Online.explain(why, on)))
	Online.invite_sent.connect(func(id, how):
		_told[id] = how
		_update()
		if how == "away":
			for f in Online.friends:
				if f.id == id:
					Kit.toast(tr("%s is away") % f.nick))
	_update()
	if not Online.friends.is_empty():
		Online.suggest_alerts()


func _mine() -> void:
	var top := Kit.row(20)
	var c := Kit.column(0)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.add_child(Kit.label(tr("Your code"), 30, Kit.MUTED))
	var code := Kit.label("", 64, Kit.BRASS, false, 700)
	c.add_child(code)
	top.add_child(c)
	var share := Kit.icon_button("share", tr("Share"))
	share.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	share.pressed.connect(func(): Online.share(tr("Add me in Nightfelt with the code %s") % Online.me.code))
	top.add_child(share)
	body.add_child(top)
	var n := Kit.option(tr("Nickname"))
	var r := Kit.row(16)
	var nick := Kit.field("", Online.NICK, Online.me.nick)
	var save := Kit.button(tr("Save"))
	save.disabled = true
	nick.text_changed.connect(func(text): save.disabled = text.strip_edges() in ["", Online.me.nick])
	var send := func():
		if save.disabled:
			return
		save.disabled = true
		nick.release_focus()
		if not Online.say({"t": "nick", "nick": nick.text}):
			save.disabled = false
			Kit.toast(Online.explain("offline"))
	nick.text_submitted.connect(func(_t): send.call())
	save.pressed.connect(send)
	r.add_child(nick)
	r.add_child(save)
	n.add_child(r)
	body.add_child(n)
	if Online.alerts():
		_alerts()
	var show := func():
		if not Online.known():
			close()
			return
		code.text = Online.me.code.left(4) + " " + Online.me.code.substr(4)
	show.call()
	Online.changed.connect(show)


func _alerts() -> void:
	var c := Kit.option(tr("Invite notifications"))
	var choice := Kit.column(0)
	c.add_child(choice)
	body.add_child(c)
	var show := func():
		for old in choice.get_children():
			choice.remove_child(old)
			old.queue_free()
		choice.add_child(Kit.segments([[tr("On"), 1], [tr("Off"), 0]], int(Online.alerts_on()), func(v):
			if not Online.set_alerts(v == 1):
				Kit.toast(Online.explain("offline"))
				Online.changed.emit.call_deferred()))
	show.call()
	Online.changed.connect(show)


func _heading(text: String) -> void:
	_lists.add_child(Kit.label(text, 34, Kit.IVORY, false, 600))


func _row(who: Dictionary, detail := "", lit := false) -> HBoxContainer:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", Kit.box(Color(Kit.RAISED, 0.8), 28, Color(Kit.IVORY, 0.08), 2, Vector2(30, 12)))
	var r := Kit.row(16)
	r.custom_minimum_size.y = 100
	box.add_child(r)
	var c := Kit.column(0)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var n := Kit.label(who.nick, 38, Kit.IVORY, false, 600)
	n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	n.custom_minimum_size.x = 60
	c.add_child(n)
	if detail != "":
		c.add_child(Kit.label(detail, 28, Kit.GOOD if lit else Kit.MUTED))
	r.add_child(c)
	_lists.add_child(box)
	return r


func _button(r: HBoxContainer, text: String, then: Callable, primary := false, off := false) -> void:
	var b := Kit.button(text, primary, 34)
	b.custom_minimum_size = Vector2(130, 96)
	b.disabled = off
	if then.is_valid():
		b.pressed.connect(then)
	r.add_child(b)


func _more(r: HBoxContainer, who: Dictionary) -> void:
	var b := Kit.icon_button("menu", who.nick, 96)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(func(): Kit.open(PersonSheet.new(who)))
	r.add_child(b)


func _update() -> void:
	if not Online.known():
		close()
		return
	if _adding:
		_adding = false
		Kit.toast(tr("Request sent"))
	for c in _lists.get_children():
		_lists.remove_child(c)
		c.queue_free()
	if not Online.online():
		_lists.add_child(Kit.label(tr("Connecting"), 34, Kit.MUTED))
	if not Online.at_table() and not Online.invites.is_empty():
		_heading(tr("Invites"))
		for i in Online.invites:
			var r := _row(i.from, tr(Games.title(i.kind)))
			_button(r, tr("Join"), func():
				Online.dismiss(i.room)
				Online.join(i.room), true)
	if not Online.asks.is_empty():
		_heading(tr("Requests"))
		for a in Online.asks:
			var r := _row(a)
			_button(r, tr("Accept"), func(): Online.say({"t": "accept", "id": a.id}), true)
			_button(r, tr("Refuse"), func(): Online.say({"t": "refuse", "id": a.id}))
	if not Online.friends.is_empty():
		_heading(tr("Friends"))
	var seated: Array = Online.table.get("players", []).filter(func(p): return p != null).map(func(p): return p.id)
	var watching: Array = Online.table.get("watching", []).map(func(p): return p.id)
	for f in Online.friends:
		var r := _row(f, tr("Online") if f.online else tr("Offline"), f.online)
		if Online.at_table():
			if f.id in seated:
				_button(r, tr("Seated"), Callable(), false, true)
			elif f.id in watching:
				_button(r, tr("Here"), Callable(), false, true)
			else:
				var sent: bool = _told.get(f.id, "away") != "away"
				_button(r, tr("Invited") if sent else tr("Invite"), Online.invite.bind(f.id), not sent, sent)
		_more(r, f)
	if Online.at_table():
		return
	if not Online.blocked.is_empty():
		var b := Kit.button(tr("Blocked players"))
		b.pressed.connect(func():
			_show_blocked = not _show_blocked
			_update())
		_lists.add_child(b)
		if _show_blocked:
			for p in Online.blocked:
				_button(_row(p), tr("Unblock"), Online.block.bind(p.id, false))
	var gone := Kit.button(tr("Delete account"))
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		gone.add_theme_color_override(state, Kit.WARN)
	gone.pressed.connect(_erase)
	_lists.add_child(gone)


func _erase() -> void:
	var sheet := PersonSheet.confirm(tr("Delete your account?"), tr("Delete"), func():
		if not Online.delete_account():
			Kit.toast(Online.explain("offline")))
	sheet.body.add_child(Kit.paragraph(tr("Your nickname, code and friends are erased and can't be brought back."), 36))
	Kit.open(sheet)
