class_name ReactSheet
extends Sheet


func _init() -> void:
	super(tr("Reactions"), 800)


func _ready() -> void:
	super()
	var v := get_viewport_rect().size
	var grid := GridContainer.new()
	grid.columns = 4 if v.y > v.x else 6
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	grid.add_theme_constant_override("h_separation", 22 if v.y > v.x else 14)
	grid.add_theme_constant_override("v_separation", 22)
	for i in Online.REACTIONS.size():
		var b := Kit.icon_button("react_" + Online.REACTIONS[i], "", 150 if v.y > v.x else 104)
		b.add_theme_constant_override("icon_max_width", 100)
		for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
			b.add_theme_color_override(state, Color.WHITE)
		for state in ["normal", "hover", "pressed", "focus"]:
			var s: StyleBoxFlat = b.get_theme_stylebox(state)
			for side in 4:
				s.set_content_margin(side, 22 if v.y > v.x else 14)
		b.pressed.connect(func():
			Online.tell({"t": "react", "r": i})
			close())
		grid.add_child(b)
	body.add_child(grid)
