class_name LobbySheet
extends Sheet

var _seats: GridContainer
var _code: Label
var _rules: Label
var _start: Button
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
	_seats = GridContainer.new()
	_seats.columns = 2 if _wide else 1
	_seats.add_theme_constant_override("h_separation", 24)
	_seats.add_theme_constant_override("v_separation", 14)
	body.add_child(_seats)
	var invite := Kit.button(tr("Invite friends"))
	invite.pressed.connect(func(): Kit.open(FriendsSheet.new()))
	var out := Kit.button(tr("Leave"))
	out.pressed.connect(back)
	_start = Kit.button("", true)
	_start.pressed.connect(func():
		_start.disabled = true
		Online.tell({"t": "start"}))
	var f := Kit.row(18)
	for b in ([out, invite, _start] if _wide else [out, _start]):
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		f.add_child(b)
	if not _wide:
		footer.add_child(invite)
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
	for c in _seats.get_children():
		_seats.remove_child(c)
		c.queue_free()
	var teams: bool = Games.INFO[t.kind].teams
	var order := range(t.seats)
	if teams and _wide:
		for side in 2:
			_seats.add_child(_team(side))
	elif teams:
		order = [0, 2, 1, 3]
	for i in order.size():
		if teams and not _wide and i % 2 == 0:
			_seats.add_child(_team(i / 2))
		_seats.add_child(_seat(order[i], teams))
	var link := Online.table_live()
	_start.disabled = not (Online.hosting() and link)
	_start.text = tr("Reconnecting") if not link else (tr("Start") if Online.hosting() else tr("Waiting for %s") % Online.host_name())


func _team(side: int) -> Label:
	return Kit.label(tr("Partners"), 28, Hud.TONES[side].lightened(0.15), false, 650)


func _seat(seat: int, teams: bool) -> PanelContainer:
	var t := Online.table
	var p = t.players[seat]
	var mine: bool = seat == t.seat
	var box := PanelContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_stylebox_override("panel", Kit.box(Color(Kit.RAISED, 0.9 if p else 0.45), 28, Color(Kit.BRASS, 0.8) if mine else Color(Kit.IVORY, 0.08), 3 if mine else 2, Vector2(28, 14)))
	var r := Kit.row(20)
	r.custom_minimum_size.y = 96
	box.add_child(r)
	var tone: Color = Hud.TONES[seat % 2 if teams else seat]
	var dot := PanelContainer.new()
	dot.add_theme_stylebox_override("panel", Kit.box(tone.darkened(0.62), 36, Color(tone, 0.6), 2, Vector2(0, 0)))
	dot.custom_minimum_size = Vector2(72, 72)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var letter := Kit.label(p.nick.left(1).to_upper() if p else "", 38, tone.lightened(0.35), true, 600)
	letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dot.add_child(letter)
	r.add_child(dot)
	var name_label := Kit.label(p.nick if p else tr("Computer"), 38, Kit.IVORY if p else Kit.MUTED, false, 600 if p else 500)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.custom_minimum_size.x = 60
	r.add_child(name_label)
	if p and p.id == t.host:
		r.add_child(Kit.picture(load("res://icons/crown.png"), 44, Kit.BRASS))
	var small := func(icon: String, tip: String, then: Callable):
		var b := Kit.icon_button(icon, tip, 96)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.pressed.connect(then)
		r.add_child(b)
	if not mine and (p == null or Online.hosting()):
		small.call("swap", tr("Sit here"), func(): Online.tell({"t": "sit", "seat": seat}))
	if p and not mine:
		small.call("menu", p.nick, func(): Kit.open(PersonSheet.new(p)))
	return box
