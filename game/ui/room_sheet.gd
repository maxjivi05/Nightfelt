class_name RoomSheet
extends Sheet

var _kind := ""
var _players := 4
var _options := {}


func _init(kind: String, players: int, options: Dictionary) -> void:
	super(tr("Play with friends"), 860)
	_kind = kind
	_players = players
	_options = options


func _ready() -> void:
	super()
	if Online.known():
		_choices()
		return
	var form := NameForm.new()
	form.done.connect(func():
		form.queue_free()
		_choices())
	body.add_child(form)


func _choices() -> void:
	var make := Kit.button(tr("Create a table"), true)
	make.pressed.connect(func():
		make.disabled = true
		var why: String = await Online.create(_kind, _players, _options, int(Config.get_value("play", "room_clock")))
		if why != "":
			make.disabled = false
			Kit.toast(Online.explain(why)))
	var timer := Kit.column(14)
	timer.add_child(Kit.label(tr("Turn timer"), 34, Kit.IVORY, false, 600))
	timer.add_child(Kit.segments(Games.clocks(), Config.get_value("play", "room_clock"), func(v): Config.put("play", "room_clock", v)))
	body.add_child(timer)
	body.add_child(make)
	var c := Kit.column(14)
	c.add_child(Kit.label(tr("Join with a code"), 34, Kit.IVORY, false, 600))
	var r := Kit.row(16)
	var code := Kit.field("", 8)
	code.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_DEFAULT
	var go := Kit.button(tr("Join"))
	go.disabled = true
	code.text_changed.connect(func(text: String):
		var kept := ""
		for ch in text.to_upper():
			if ch in Online.LETTERS and kept.length() < Online.CODE:
				kept += ch
		if kept != text:
			code.text = kept
			code.caret_column = kept.length()
		go.disabled = kept.length() < Online.CODE)
	var join := func():
		if not go.disabled:
			go.disabled = true
			Online.join(code.text)
	code.text_submitted.connect(func(_text): join.call())
	go.pressed.connect(join)
	Online.refused.connect(func(_why):
		if is_inside_tree():
			go.disabled = code.text.length() < Online.CODE)
	r.add_child(code)
	r.add_child(go)
	c.add_child(r)
	body.add_child(c)
