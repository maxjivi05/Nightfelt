class_name SeatMap
extends VBoxContainer

const CHIP := 112.0
const RIM := 26.0

var _table := Control.new()
var _crowd := HFlowContainer.new()


static func ask(seat: int) -> void:
	var t := Online.table
	var p = t.players[seat]
	if seat == t.seat:
		ask_to_stand()
	elif p:
		Kit.open(PersonSheet.new(p))
	elif Online.promised(seat) == Online.me.id:
		Online.tell({"t": "stay"})
	elif Online.promised(seat) != "":
		Kit.toast(Online.explain("taken"))
	elif t.stage == "lobby" and t.seat < 0:
		_sit(seat)
	else:
		var question: String = tr_text("Move to this seat?")
		if t.stage != "lobby":
			question = tr_text("Take %s's seat after this hand?" if Online.waits_for(seat) else "Take %s's seat?") % Online.sitter(seat)
		Kit.open(PersonSheet.confirm(question, tr_text("Move") if t.seat >= 0 else tr_text("Sit down"), _sit.bind(seat)))


static func ask_to_stand() -> void:
	Kit.open(PersonSheet.confirm(tr_text("Give up your seat?"), tr_text("Stand up"), func(): Online.tell({"t": "stand"})))


static func tr_text(text: String) -> String:
	return TranslationServer.translate(text)


static func _sit(seat: int) -> void:
	Online.tell({"t": "sit", "seat": seat})


func _ready() -> void:
	add_theme_constant_override("separation", 20)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_table.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_table.draw.connect(_draw_table)
	_table.resized.connect(_arrange)
	add_child(_table)
	_crowd.add_theme_constant_override("h_separation", 14)
	_crowd.add_theme_constant_override("v_separation", 14)
	add_child(_crowd)
	var v := get_viewport_rect().size
	_table.custom_minimum_size.y = clampf(v.y - 620.0, 390.0, 470.0) if v.x > v.y else 600.0
	Online.seated.connect(refresh)
	refresh()


func refresh() -> void:
	var t := Online.table
	if t.is_empty():
		return
	var focus := -1
	for c in _table.get_children():
		if c.has_focus():
			focus = c.get_meta("seat")
		_table.remove_child(c)
		c.queue_free()
	for i in int(t.seats):
		var chip := _chip(_seat(i))
		_table.add_child(chip)
		if focus == chip.get_meta("seat"):
			chip.grab_focus()
	for c in _crowd.get_children():
		_crowd.remove_child(c)
		c.queue_free()
	var watching: Array = t.watching.filter(func(w): return w.id != Online.me.id)
	_crowd.visible = not watching.is_empty()
	if _crowd.visible:
		var title := Kit.label(tr("Standing") if t.stage == "lobby" else tr("Watching"), 32, Kit.MUTED)
		title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_crowd.add_child(title)
	for w in watching:
		var b := Kit.button(w.nick, false, 32)
		b.pressed.connect(func(): Kit.open(PersonSheet.new(w)))
		_crowd.add_child(b)
	_arrange()
	_table.queue_redraw()


func _seat(place: int) -> int:
	return place if Online.table.stage == "lobby" else Online.far(place)


func _teams() -> bool:
	return Games.INFO[Online.table.kind].teams


func _tone(seat: int) -> Color:
	var place: int = seat if Online.table.stage == "lobby" else Online.near(seat)
	return Hud.TONES[place % 2 if _teams() else place]


func _chip(seat: int) -> Button:
	var t := Online.table
	var p = t.players[seat]
	var mine: bool = seat == t.seat
	var promised := Online.promised(seat)
	var b := Kit.button("")
	b.set_meta("seat", seat)
	for state in ["normal", "hover", "pressed"]:
		var fill := Color(Kit.RAISED if p else Kit.PANEL, 0.97)
		var line := Color(Kit.BRASS, 0.9) if mine else Color(Kit.IVORY, 0.12 if p else 0.3)
		b.add_theme_stylebox_override(state, Kit.box(fill.lightened(0.07) if state == "hover" else fill, 32, line, 3 if mine else 2, Vector2.ZERO, 12))
	var r := Kit.row(16)
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	r.offset_left = 18
	r.offset_right = -18
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(r)
	var tone := _tone(seat)
	var dot := PanelContainer.new()
	dot.add_theme_stylebox_override("panel", Kit.box(tone.darkened(0.62), 34, Color(tone, 0.6), 2, Vector2.ZERO))
	dot.custom_minimum_size = Vector2(68, 68)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var letter := Kit.label(p.nick.left(1).to_upper() if p else "+", 36, tone.lightened(0.35), p != null, 600)
	letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dot.add_child(letter)
	r.add_child(dot)
	var words := Kit.column(0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_child(words)
	var under := ""
	if promised != "":
		under = tr("%s is next") % Online.nick_of(promised)
	elif p == null:
		under = tr("Sit here") if t.stage == "lobby" else tr("Computer")
	elif p.away or not p.here:
		under = tr("Away")
	elif _teams() and t.seat >= 0 and seat != t.seat and seat % 2 == t.seat % 2:
		under = tr("Your partner")
	for line in [[p.nick if p else (tr("Computer") if t.stage == "lobby" else Online.sitter(seat)), 34, Kit.IVORY if p else Kit.MUTED, 620], [under, 27, Kit.BRASS if promised != "" else Kit.MUTED, 500]]:
		if line[0] == "":
			continue
		var l := Kit.label(line[0], line[1], line[2], false, line[3])
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.custom_minimum_size.x = 40
		words.add_child(l)
	if p and p.id == t.host:
		r.add_child(Kit.picture(load("res://icons/crown.png"), 38, Kit.BRASS))
	b.tooltip_text = p.nick if p else tr("Sit here")
	b.pressed.connect(SeatMap.ask.bind(seat))
	return b


func _spot(place: int, chip: Vector2) -> Vector2:
	var room := (_table.size - chip) * 0.5
	return room + Match.side_of(place, Online.table.seats) * (room - Vector2(4, 12))


func _chip_size() -> Vector2:
	return Vector2(clampf(_table.size.x * 0.37, 240.0, 350.0), CHIP)


func _arrange() -> void:
	var chip := _chip_size()
	for i in _table.get_child_count():
		var c: Button = _table.get_child(i)
		c.size = chip
		c.position = _spot(i, chip)


func _draw_table() -> void:
	var chip := _chip_size()
	var felt := Rect2(Vector2(chip.x * 0.5, chip.y * 0.5), _table.size - chip)
	var round := int(minf(felt.size.x, felt.size.y) * 0.36)
	_table.draw_style_box(Kit.box(Color(0.36, 0.17, 0.07), round, Color(Kit.BRASS, 0.55), 3, Vector2.ZERO, 18), felt)
	_table.draw_style_box(Kit.box(Color(0.105, 0.13, 0.235), round - int(RIM), Color(Kit.BRASS, 0.35), 2, Vector2.ZERO), felt.grow(-RIM))
	if Online.table.is_empty() or not _teams():
		return
	for i in 2:
		var tone := _tone(_seat(i))
		_table.draw_line(_spot(i, chip) + chip * 0.5, _spot(i + 2, chip) + chip * 0.5, Color(tone, 0.5), 5.0, true)
