class_name LobbySheet
extends Sheet

var _code: Label
var _rules: Label
var _start: Button
var _stand: Button
var _wide := false


func _init() -> void:
	super("", 900, false)


func _ready() -> void:
	_wide = get_viewport_rect().size.x > get_viewport_rect().size.y
	_width = 1500.0 if _wide else 900.0
	super()
	var r := Kit.row(24)
	_code = Kit.label("", 84, Kit.BRASS, false, 700)
	_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(_code)
	var share := Kit.icon_button("share", tr("Share"))
	share.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	share.pressed.connect(func(): Online.share(tr("Join my %s table in Nightfelt with the code %s") % [tr(Games.title(Online.table.kind)), Online.code]))
	r.add_child(share)
	body.add_child(r)
	_rules = Kit.paragraph("", 32)
	body.add_child(_rules)
	body.add_child(SeatMap.new())
	var invite := Kit.button(tr("Invite friends"))
	invite.pressed.connect(func(): Kit.open(FriendsSheet.new()))
	var out := Kit.button(tr("Leave"))
	out.pressed.connect(back)
	_stand = Kit.button(tr("Stand up"))
	_stand.pressed.connect(SeatMap.ask_to_stand)
	_start = Kit.button("", true)
	_start.pressed.connect(func():
		_start.disabled = true
		Online.tell({"t": "start"}))
	var f := Kit.row(18)
	for b in ([out, _stand, invite, _start] if _wide else [out, _start]):
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		f.add_child(b)
	if not _wide:
		var more := Kit.row(18)
		for b in [_stand, invite]:
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			more.add_child(b)
		footer.add_child(more)
	footer.add_child(f)
	Online.seated.connect(_update)
	Online.linked.connect(func(_on): _update())
	_update()


func back() -> void:
	Online.leave()
	close()


func _update() -> void:
	var t := Online.table
	if t.is_empty() or not is_in_group("sheets"):
		return
	_title.text = tr(Games.title(t.kind))
	_code.text = Online.code
	var parts := []
	for o in Games.INFO[t.kind].options:
		if not t.options.has(o.key):
			continue
		for v in o.values:
			if v[1] == t.options[o.key]:
				parts.append("%s: %s" % [tr(o.label), tr(v[0])])
	for v in Games.clocks():
		if v[1] == int(t.get("limit", 60)):
			parts.append("%s: %s" % [tr("Turn timer"), tr(v[0])])
	_rules.text = " · ".join(parts)
	var link := Online.table_live()
	var ready: bool = t.players.any(func(p): return p != null)
	_stand.visible = t.seat >= 0
	_start.disabled = not (Online.hosting() and link and ready)
	if not link:
		_start.text = tr("Reconnecting")
	elif Online.hosting():
		_start.text = tr("Start")
	else:
		_start.text = tr("Pick a seat") if t.seat < 0 else tr("Waiting for %s") % Online.host_name()
