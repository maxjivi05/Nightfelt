class_name Sheet
extends Control

signal closed

var body: VBoxContainer
var footer: BoxContainer
var _panel: PanelContainer
var _scroll: ScrollContainer
var _width := 760.0
var _title: Label
var _head: VBoxContainer
var _dismiss := true
var _keys := 0.0


func _init(title: String, width := 760.0, dismiss := true) -> void:
	_width = width
	_dismiss = dismiss
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0.01, 0.012, 0.03, 0.62)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	_panel = Kit.panel(Color(Kit.PANEL, 0.985))
	add_child(_panel)
	var outer := Kit.column(34)
	_panel.add_child(outer)
	_head = Kit.column(18)
	outer.add_child(_head)
	var bar := Kit.row(20)
	_head.add_child(bar)
	_title = Kit.label(title, 64, Kit.IVORY, true, 600)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bar.add_child(_title)
	if dismiss:
		var x := Kit.icon_button("close", tr("Close"), 92)
		x.pressed.connect(close)
		x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.add_child(x)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.follow_focus = true
	outer.add_child(_scroll)
	body = Kit.column(24)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(body)
	footer = BoxContainer.new()
	footer.add_theme_constant_override("separation", 20)
	footer.child_entered_tree.connect(func(c): c.size_flags_horizontal = SIZE_EXPAND_FILL)
	footer.visible = false
	outer.add_child(footer)


func _ready() -> void:
	add_to_group("sheets")
	Sound.play("open")
	body.minimum_size_changed.connect(_fit)
	resized.connect(_fit)
	for part in [_head, footer]:
		part.minimum_size_changed.connect(_fit)
	_panel.minimum_size_changed.connect(_center, CONNECT_DEFERRED)
	_fit.call_deferred()
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.16)
	_panel.set_deferred("scale", Vector2.ONE)


func _process(_delta: float) -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return
	var keys := DisplayServer.virtual_keyboard_get_height() * get_viewport_rect().size.y / maxf(DisplayServer.window_get_size().y, 1.0)
	if keys != _keys:
		_keys = keys
		_fit()


func crown() -> void:
	var p := Kit.picture(load("res://icons/crown.png"), 110, Kit.BRASS)
	_head.add_child(p)
	_head.move_child(p, 0)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _fit() -> void:
	if not is_inside_tree():
		return
	var v := get_viewport_rect().size
	var m := Kit.safe_margins(v)
	v.y -= _keys
	var wide := v.x > v.y + _keys
	footer.vertical = not wide
	var w := minf(_width * (1.35 if wide and _width >= 900.0 else 1.0), v.x - 64 - m.x - m.z)
	var inner := w - 96
	_scroll.custom_minimum_size = Vector2(inner, 0)
	var room := v.y - m.y - m.w - 80 - 88 - 34 - _head.get_combined_minimum_size().y
	footer.visible = footer.get_child_count() > 0
	if footer.visible:
		room -= footer.get_combined_minimum_size().y + 34
	_scroll.custom_minimum_size = Vector2(inner, clampf(room, 0.0, body.get_combined_minimum_size().y))
	_center()


func _center() -> void:
	var v := get_viewport_rect().size - Vector2(0, _keys)
	_panel.reset_size()
	_panel.position = ((v - _panel.size) * 0.5).max(Vector2(32, 32))


func _gui_input(event: InputEvent) -> void:
	if _dismiss and event is InputEventMouseButton and event.pressed and not _panel.get_rect().has_point(event.position):
		close()


func back() -> void:
	if _dismiss:
		close()


func close() -> void:
	if not is_in_group("sheets"):
		return
	remove_from_group("sheets")
	Sound.play("close")
	closed.emit()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	var t := create_tween()
	t.tween_property(self, "modulate:a", 0.0, 0.14)
	t.tween_callback(queue_free)
