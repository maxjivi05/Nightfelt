class_name Banner
extends PanelContainer


func _init(title: String, action: String, yes: Callable, no: Callable) -> void:
	add_to_group("banner")
	add_theme_stylebox_override("panel", Kit.box(Color(Kit.PANEL, 0.98), 40, Color(Kit.BRASS, 0.6), 3, Vector2(36, 22), 40))
	var r := Kit.row(18)
	add_child(r)
	var words := Kit.paragraph(title, 36, Kit.IVORY)
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(words)
	var go := Kit.button(action, true)
	go.custom_minimum_size = Vector2(170, 108)
	go.pressed.connect(func():
		_end()
		yes.call())
	r.add_child(go)
	var x := Kit.icon_button("close", tr("Close"), 100)
	x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	x.pressed.connect(func():
		_end()
		no.call())
	r.add_child(x)


func _ready() -> void:
	_place()
	get_viewport().size_changed.connect(_place)
	Sound.play("turn", 0.7)
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.18)


func _place() -> void:
	var v := get_viewport_rect().size
	var m := Kit.safe_margins(v)
	custom_minimum_size.x = minf(960.0, v.x - 48 - m.x - m.z)
	reset_size.call_deferred()
	position = Vector2((v.x - custom_minimum_size.x) * 0.5, m.y + 24)


func _end() -> void:
	remove_from_group("banner")
	mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	var t := create_tween()
	t.tween_property(self, "modulate:a", 0.0, 0.14)
	t.tween_callback(queue_free)
