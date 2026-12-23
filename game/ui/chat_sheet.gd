class_name ChatSheet
extends Sheet

var _lines := 0


func _init() -> void:
	super(tr("Chat"), 940)
	body.add_theme_constant_override("separation", 16)


func _ready() -> void:
	super()
	add_to_group("chat")
	var r := Kit.row(16)
	var text := Kit.field(tr("Message"), Online.LINE)
	var send := Kit.button(tr("Send"), true)
	var say := func():
		if text.text.strip_edges() == "":
			return
		if Online.tell({"t": "chat", "text": text.text}):
			text.clear()
		else:
			Kit.toast(Online.explain("offline"))
	text.text_submitted.connect(func(_t):
		say.call()
		text.grab_focus())
	send.pressed.connect(say)
	r.add_child(text)
	r.add_child(send)
	footer.add_child(r)
	Online.chatted.connect(_add)
	for line in Online.chat:
		_add(line)


func _add(line: Dictionary) -> void:
	Online.unread = 0
	_lines += 1
	var room := minf(_width, get_viewport_rect().size.x - 64) - 96.0
	var bubble := PanelContainer.new()
	bubble.add_theme_stylebox_override("panel", Kit.box(Kit.BRASS if line.mine else Kit.RAISED, 28, Color.TRANSPARENT, 0, Vector2(28, 16)))
	bubble.size_flags_horizontal = Control.SIZE_SHRINK_END if line.mine else Control.SIZE_SHRINK_BEGIN
	var c := Kit.column(2)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble.add_child(c)
	if not line.mine:
		c.add_child(Kit.label(line.nick, 28, Kit.BRASS, false, 650))
	var words := Kit.paragraph(line.text, 36, Kit.INK if line.mine else Kit.IVORY)
	words.custom_minimum_size.x = minf(room * 0.74, Kit.font(false, 500).get_string_size(line.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 36).x + 4)
	c.add_child(words)
	bubble.mouse_filter = Control.MOUSE_FILTER_PASS
	if not line.mine:
		bubble.gui_input.connect(func(e: InputEvent):
			if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and not e.pressed and Rect2(Vector2.ZERO, bubble.size).has_point(e.position):
				Kit.open(PersonSheet.new({"id": line.id, "nick": line.nick})))
	body.add_child(bubble)
	for i in 3:
		await get_tree().process_frame
		if not is_inside_tree():
			return
	_scroll.scroll_vertical = int(body.size.y)
