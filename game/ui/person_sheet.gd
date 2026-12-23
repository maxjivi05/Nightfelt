class_name PersonSheet
extends Sheet

var _who := {}
var _voice: Voice
var _seat := -1
var _grid: GridContainer


func _init(who: Dictionary, voice: Voice = null, seat := -1) -> void:
	super(who.nick, 720)
	_who = who
	_voice = voice
	_seat = seat


func _ready() -> void:
	var wide := get_viewport_rect().size.x > get_viewport_rect().size.y
	_width = 1160.0 if wide else 720.0
	super()
	_grid = GridContainer.new()
	_grid.columns = 2 if wide else 1
	_grid.add_theme_constant_override("h_separation", 24)
	_grid.add_theme_constant_override("v_separation", 24)
	body.add_child(_grid)
	var id: String = _who.id
	var here: bool = Online.table.get("players", []).any(func(p): return p != null and p.id == id)
	if Online.is_blocked(id):
		_add(tr("Unblock"), func(): Online.block(id, false), true)
	elif Online.is_friend(id):
		if Online.at_table() and not here and Online.table.stage == "lobby":
			_add(tr("Invite"), func(): Online.invite(id), true)
	else:
		_add(tr("Add friend"), func():
			if Online.say({"t": "add", "id": id}):
				Kit.toast(tr("Request sent"))
			else:
				Kit.toast(Online.explain("offline")), true)
	if here:
		_add(tr("Unmute voice") if Online.is_muted(id) else tr("Mute voice"), func(): Online.mute(id, not Online.is_muted(id)))
	if _voice and _voice.on and not _voice.is_player_muted(_seat):
		var c := Kit.column(14)
		c.add_child(Kit.label(tr("Voice volume"), 34, Kit.IVORY, false, 600))
		c.add_child(Kit.segments([["50%", 0.5], ["100%", 1.0], ["150%", 1.5], ["200%", 2.0]], _voice.get_player_volume(_seat), func(v): _voice.set_player_volume(_seat, v)))
		body.add_child(c)
		body.move_child(c, 0)
	if Online.is_friend(id):
		_add(tr("Remove friend"), func(): _sure(tr("Remove %s?") % _who.nick, tr("Remove"), func(): Online.say({"t": "remove", "id": id})))
	if not Online.is_blocked(id):
		_add(tr("Block"), func(): _sure(tr("Block %s?") % _who.nick, tr("Block"), func(): Online.block(id, true)))
	if Online.at_table():
		_add(tr("Report"), _report)
	if here and Online.hosting():
		_add(tr("Remove from the table"), func(): _sure(tr("Remove %s?") % _who.nick, tr("Remove"), func(): Online.tell({"t": "remove", "id": id})))


func _add(text: String, then: Callable, primary := false) -> void:
	var b := Kit.button(text, primary)
	b.pressed.connect(func():
		close()
		then.call())
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_child(b)


func _sure(question: String, action: String, then: Callable) -> void:
	Kit.open(PersonSheet.confirm(question, action, then))


static func confirm(question: String, action: String, then: Callable) -> Sheet:
	var sheet := Sheet.new(question, 760)
	var no := Kit.button(TranslationServer.translate("Cancel"))
	var yes := Kit.button(action, true)
	var r := Kit.row(20)
	for b in [no, yes]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(b)
	no.pressed.connect(sheet.close)
	yes.pressed.connect(func():
		sheet.close()
		then.call())
	sheet.footer.add_child(r)
	return sheet


func _report() -> void:
	var sheet := Sheet.new(tr("Report %s") % _who.nick, 760)
	for reason in [[tr("Rude or hateful messages"), "messages"], [tr("Offensive nickname"), "nickname"], [tr("Rude or hateful voice"), "voice"], [tr("Spoiling the game"), "spoiling"]]:
		var b := Kit.button(reason[0])
		b.pressed.connect(func():
			sheet.close()
			Online.tell({"t": "report", "id": _who.id, "reason": reason[1]}))
		sheet.body.add_child(b)
	Kit.open(sheet)
