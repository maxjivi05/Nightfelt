class_name Plate
extends Control

var seat := 0
var who := ""
var detail := ""
var score := ""
var active := false
var dealer := false
var tone := Kit.BRASS
var compact := false
var _spin := 0.0
var _bubble: PanelContainer
var _glow := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(300, 96)
	size = custom_minimum_size


func _process(delta: float) -> void:
	_glow = move_toward(_glow, 1.0 if active else 0.0, delta * 4.0)
	if active or _glow > 0.0:
		_spin += delta * 2.2
		queue_redraw()


func refresh() -> void:
	var f := Kit.font(false, 650)
	var g := Kit.font(false, 500)
	var w := maxf(f.get_string_size(who, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x, g.get_string_size(detail, HORIZONTAL_ALIGNMENT_LEFT, -1, 28).x)
	var extra := f.get_string_size(score, HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x + 30 if score != "" else 0.0
	size = Vector2(96 + 14 + w + extra + 26, 96)
	queue_redraw()


func _draw() -> void:
	var s := Kit.box(Color(Kit.PANEL, 0.88), 48, Color(Kit.IVORY, 0.10), 2, Vector2.ZERO, 16)
	draw_style_box(s, Rect2(Vector2.ZERO, size))
	var c := Vector2(48, 48)
	draw_circle(c, 36, Color(tone.darkened(0.62)))
	draw_arc(c, 37, 0, TAU, 64, Color(tone, 0.55), 2.5, true)
	if _glow > 0.0:
		draw_arc(c, 42, _spin, _spin + TAU * 0.7, 48, Color(Kit.BRASS, _glow), 5.0, true)
	var display := Kit.font(true, 600)
	var letter := who.left(1)
	var lw := display.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 42)
	draw_string(display, c + Vector2(-lw.x * 0.5, 14), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 42, tone.lightened(0.35))
	var one := detail == ""
	draw_string(Kit.font(false, 650), Vector2(106, 59 if one else 43), who, HORIZONTAL_ALIGNMENT_LEFT, -1, 32, Kit.IVORY)
	if not one:
		draw_string(Kit.font(false, 500), Vector2(106, 76), detail, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Kit.MUTED)
	if score != "":
		var sw := Kit.font(false, 650).get_string_size(score, HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x
		draw_string(Kit.font(false, 650), Vector2(size.x - sw - 28, 61), score, HORIZONTAL_ALIGNMENT_LEFT, -1, 38, Kit.BRASS)
	if dealer:
		draw_circle(Vector2(80, 80), 15, Kit.IVORY)
		draw_string(Kit.font(false, 700), Vector2(72, 88), "D", HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Kit.INK)


func say(text: String, kind: int, below: bool) -> void:
	if _bubble:
		_bubble.queue_free()
	_bubble = PanelContainer.new()
	var fill: Color = [Color(Kit.RAISED, 0.97), Kit.IVORY, Kit.BRASS, Kit.WARN][kind]
	_bubble.add_theme_stylebox_override("panel", Kit.box(fill, 30, Color.TRANSPARENT, 0, Vector2(30, 12), 18))
	_bubble.add_child(Kit.label(text, 40, Kit.IVORY if kind == 0 else Kit.INK, false, 700))
	_bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bubble)
	_bubble.reset_size()
	_bubble.position = Vector2((size.x - _bubble.size.x) * 0.5, size.y + 14 if below else -_bubble.size.y - 14)
	_bubble.pivot_offset = _bubble.size * 0.5
	_bubble.scale = Vector2.ONE * 0.6
	_bubble.modulate.a = 0.0
	var b := _bubble
	var t := b.create_tween()
	t.set_parallel()
	t.tween_property(b, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(b, "modulate:a", 1.0, 0.12)
	t.chain().tween_interval(1.25)
	t.chain().tween_property(b, "modulate:a", 0.0, 0.25)
	t.chain().tween_callback(b.queue_free)
	b.tree_exited.connect(func(): if _bubble == b: _bubble = null)
