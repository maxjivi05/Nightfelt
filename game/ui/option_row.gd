class_name OptionRow
extends BoxContainer

const ASIDE := 380.0

var _title: Label


func _init(title: String) -> void:
	add_theme_constant_override("separation", 14)
	size_flags_horizontal = SIZE_EXPAND_FILL
	_title = Kit.label(title, 34, Kit.IVORY, false, 600)
	add_child(_title)
	child_entered_tree.connect(func(c): if c != _title: c.size_flags_horizontal = SIZE_EXPAND_FILL)


func _ready() -> void:
	get_viewport().size_changed.connect(_turn)
	_turn()


func _turn() -> void:
	var v := get_viewport_rect().size
	vertical = v.y >= v.x
	_title.custom_minimum_size.x = 0.0 if vertical else ASIDE
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF if vertical else TextServer.AUTOWRAP_WORD_SMART
