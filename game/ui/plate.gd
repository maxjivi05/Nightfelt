class_name Plate
extends Control

signal tapped

var seat := 0
var who := ""
var detail := ""
var score := ""
var active := false
var dealer := false
var tone := Kit.BRASS
var compact := false
var room := 400.0
var short := ""
var brief := false
var _shown := ""
var _under := ""
var open := false:
	set(value):
		open = value
		mouse_filter = MOUSE_FILTER_STOP if open else MOUSE_FILTER_IGNORE
var talking := false:
	set(value):
		talking = value
		queue_redraw()
var left := -1:
	set(value):
		if value != left:
			left = value
			queue_redraw()
var _spin := 0.0
var _bubble: PanelContainer
var _glow := 0.0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_STOP if open else MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(220, 96)
	size = custom_minimum_size


func _process(delta: float) -> void:
	_glow = move_toward(_glow, 1.0 if active else 0.0, delta * 4.0)
	if active or _glow > 0.0:
		_spin += delta * 2.2
		queue_redraw()


func _has_point(point: Vector2) -> bool:
	return Rect2(Vector2.ZERO, size).grow(14).has_point(point)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		if not event.pressed and _has_point(event.position):
			Sound.play("tap")
			tapped.emit()


func refresh() -> void:
	var f := Kit.font(false, 650)
	var g := Kit.font(false, 500)
	_shown = who
	_under = short if brief and short != "" else detail
	while _shown.length() > 2 and f.get_string_size(_shown, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x > room:
		_shown = _shown.trim_suffix("…").left(-1).strip_edges() + "…"
	var w := maxf(f.get_string_size(_shown, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x, g.get_string_size(_under, HORIZONTAL_ALIGNMENT_LEFT, -1, 28).x)
	var extra := f.get_string_size(score, HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x + 30 if score != "" else 0.0
	size = Vector2(96 + 14 + w + extra + 26, 96)
	queue_redraw()


func room_used() -> float:
	return Kit.font(false, 650).get_string_size(_shown, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x


func _draw() -> void:
	var s := Kit.box(Color(Kit.PANEL, 0.88), 48, Color(Kit.IVORY, 0.10), 2, Vector2.ZERO, 16)
	draw_style_box(s, Rect2(Vector2.ZERO, size))
	var c := Vector2(48, 48)
	draw_circle(c, 36, Color(tone.darkened(0.62)))
	draw_arc(c, 37, 0, TAU, 64, Color(tone, 0.55), 2.5, true)
	if _glow > 0.0:
		draw_arc(c, 42, _spin, _spin + TAU * 0.7, 48, Color(Kit.BRASS, _glow), 5.0, true)
	if talking:
		draw_arc(c, 46, 0, TAU, 64, Kit.GOOD, 6.0, true)
	var display := Kit.font(true, 700, 6)
	if left >= 0:
		var number := Kit.font(false, 700)
		var nw := number.get_string_size(str(left), HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x
		draw_string(number, c + Vector2(-nw * 0.5, 14), str(left), HORIZONTAL_ALIGNMENT_LEFT, -1, 38, Kit.WARN if left <= 10 else Kit.IVORY)
	else:
		var letter := who.left(1).to_upper()
		var lw := display.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 42)
		draw_string(display, c + Vector2(-lw.x * 0.5, 14), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 42, tone.lightened(0.35))
	var one := _under == ""
	draw_string(Kit.font(false, 650), Vector2(106, 59 if one else 43), _shown, HORIZONTAL_ALIGNMENT_LEFT, -1, 32, Kit.IVORY)
	if not one:
		draw_string(Kit.font(false, 500), Vector2(106, 76), _under, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Kit.MUTED)
	if score != "":
		var sw := Kit.font(false, 650).get_string_size(score, HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x
		draw_string(Kit.font(false, 650), Vector2(size.x - sw - 28, 61), score, HORIZONTAL_ALIGNMENT_LEFT, -1, 38, Kit.BRASS)
	if dealer:
		draw_circle(Vector2(80, 80), 15, Kit.IVORY)
		draw_string(Kit.font(false, 700), Vector2(72, 88), "D", HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Kit.INK)


func say(text: String, kind: int, below: bool) -> void:
	_pop(Kit.label(text, 40, Kit.IVORY if kind == 0 else Kit.INK, false, 700), [Color(Kit.RAISED, 0.97), Kit.IVORY, Kit.BRASS, Kit.WARN][kind], below)


func react(which: int, below: bool) -> void:
	Sound.play("react")
	_pop(Kit.picture(load("res://icons/react_%s.png" % Online.REACTIONS[which]), 110), Color(Kit.RAISED, 0.97), below, 2.2)


func _pop(what: Control, fill: Color, below: bool, stay := 1.25) -> void:
	if _bubble:
		_bubble.queue_free()
	var plates := get_parent().get_children().filter(func(c): return c is Plate)
	get_parent().move_child(self, plates[-1].get_index())
	_bubble = PanelContainer.new()
	_bubble.add_theme_stylebox_override("panel", Kit.box(fill, 30, Color.TRANSPARENT, 0, Vector2(30, 12), 18))
	_bubble.add_child(what)
	_bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bubble)
	_bubble.reset_size()
	_bubble.position = Vector2((size.x - _bubble.size.x) * 0.5, size.y + 14 if below else -_bubble.size.y - 14)
	_bubble.position.x = clampf(_bubble.position.x, 12.0 - position.x, maxf(12.0 - position.x, get_viewport_rect().size.x - 12.0 - position.x - _bubble.size.x))
	_bubble.pivot_offset = _bubble.size * 0.5
	_bubble.scale = Vector2.ONE * 0.6
	_bubble.modulate.a = 0.0
	var b := _bubble
	var t := b.create_tween()
	t.set_parallel()
	t.tween_property(b, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(b, "modulate:a", 1.0, 0.12)
	t.chain().tween_interval(stay)
	t.chain().tween_property(b, "modulate:a", 0.0, 0.25)
	t.chain().tween_callback(b.queue_free)
	b.tree_exited.connect(func(): if _bubble == b: _bubble = null)
