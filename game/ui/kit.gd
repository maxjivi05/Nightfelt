class_name Kit
extends RefCounted

const INK := Color("0c1120")
const PANEL := Color("121a2e")
const RAISED := Color("1c2742")
const IVORY := Color("f4ecda")
const MUTED := Color("a7aec2")
const BRASS := Color("d8a650")
const WARN := Color("e8737a")
const GOOD := Color("79cfa0")

static var _fonts := {}


static func font(display := false, weight := 500, optical := 28) -> Font:
	var key := "%s%d-%d" % [display, weight, optical]
	if not _fonts.has(key):
		var f := FontVariation.new()
		f.base_font = load("res://fonts/BodoniModa.ttf" if display else "res://fonts/HankenGrotesk.ttf")
		var axes := {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
		if display:
			axes[TextServerManager.get_primary_interface().name_to_tag("opsz")] = optical
		f.variation_opentype = axes
		if not display:
			f.opentype_features = {TextServerManager.get_primary_interface().name_to_tag("tnum"): 1}
		_fonts[key] = f
	return _fonts[key]


static func pill(l: Label) -> Label:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.03, 0.045, 0.095, 0.86)
	box.set_corner_radius_all(40)
	box.set_content_margin_all(10)
	box.content_margin_left = 30
	box.content_margin_right = 30
	l.add_theme_stylebox_override("normal", box)
	return l


static func label(text: String, size := 38, color := IVORY, display := false, weight := 500) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font(display, weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func paragraph(text: String, size := 36, color := MUTED) -> Label:
	var l := label(text, size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func box(color: Color, radius := 28, border := Color.TRANSPARENT, width := 0, pad := Vector2(36, 28), shadow := 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radius)
	s.corner_detail = 12
	s.set_border_width_all(width)
	s.border_color = border
	s.content_margin_left = pad.x
	s.content_margin_right = pad.x
	s.content_margin_top = pad.y
	s.content_margin_bottom = pad.y
	if shadow:
		s.shadow_size = shadow
		s.shadow_color = Color(0, 0, 0, 0.45)
		s.shadow_offset = Vector2(0, shadow * 0.35)
	return s


static func panel(color := Color(PANEL, 0.96), radius := 40, pad := Vector2(48, 44)) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(color, radius, Color(IVORY, 0.09), 2, pad, 40))
	return p


static func button(text: String, primary := false, size := 40) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(150, 118)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if primary:
		b.set_meta("primary", true)
	b.add_theme_font_override("font", font(false, 650))
	b.add_theme_font_size_override("font_size", size)
	var fill := BRASS if primary else Color(RAISED, 0.94)
	var text_color := INK if primary else IVORY
	var line := Color.TRANSPARENT if primary else Color(IVORY, 0.14)
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var c := fill
		if state == "hover":
			c = fill.lightened(0.07)
		elif state == "pressed":
			c = fill.darkened(0.14)
		elif state == "disabled":
			c = Color(RAISED, 0.5)
		var s := box(c, 30, line, 2, Vector2(38, 20), 14 if state != "disabled" else 0)
		if state == "focus":
			s.draw_center = false
			s.shadow_size = 0
			s.border_color = IVORY
			s.set_border_width_all(4)
		b.add_theme_stylebox_override(state, s)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(c, text_color)
	b.add_theme_color_override("font_disabled_color", Color(IVORY, 0.32))
	for c in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(c, text_color)
	b.add_theme_constant_override("icon_max_width", 48)
	b.add_theme_constant_override("h_separation", 18)
	_press_feel(b)
	return b


static func icon_button(icon: String, tip: String, size := 108) -> Button:
	var b := button("")
	b.icon = load("res://icons/%s.png" % icon)
	b.tooltip_text = tip
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.expand_icon = true
	b.custom_minimum_size = Vector2(size, size)
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var s: StyleBoxFlat = b.get_theme_stylebox(state).duplicate()
		s.set_corner_radius_all(size / 2)
		s.content_margin_left = size * 0.26
		s.content_margin_right = size * 0.26
		s.content_margin_top = size * 0.26
		s.content_margin_bottom = size * 0.26
		b.add_theme_stylebox_override(state, s)
	return b


static func _press_feel(b: Button) -> void:
	b.button_down.connect(func():
		Sound.play("toggle" if b.toggle_mode else "tap")
		Sound.buzz(8)
		b.pivot_offset = b.size * 0.5
		b.create_tween().tween_property(b, "scale", Vector2.ONE * 0.96, 0.06))
	b.button_up.connect(func():
		b.create_tween().tween_property(b, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT))


static func option(title: String) -> BoxContainer:
	return OptionRow.new(title)


static func segments(values: Array, current, pick: Callable) -> HFlowContainer:
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 12)
	row.add_theme_constant_override("v_separation", 12)
	var group := ButtonGroup.new()
	for v in values:
		var b := button(tr_text(v[0]), false, 34)
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(108, 92)
		b.disabled = v.size() > 2 and v[2]
		var on := box(BRASS, 24, Color.TRANSPARENT, 2, Vector2(28, 14))
		var off := box(Color(RAISED, 0.9), 24, Color(IVORY, 0.12), 2, Vector2(28, 14))
		b.add_theme_stylebox_override("normal", off)
		b.add_theme_stylebox_override("hover", off)
		b.add_theme_stylebox_override("pressed", on)
		b.add_theme_stylebox_override("hover_pressed", on)
		b.add_theme_color_override("font_pressed_color", INK)
		b.add_theme_color_override("font_hover_pressed_color", INK)
		b.set_pressed_no_signal(str(v[1]) == str(current) or (v[1] is not String and current is not String and is_equal_approx(float(v[1]), float(current))))
		b.pressed.connect(func(): pick.call(v[1]))
		row.add_child(b)
	return row


static func tr_text(text: String) -> String:
	return TranslationServer.translate(text)


static func column(gap := 24) -> VBoxContainer:
	var c := VBoxContainer.new()
	c.add_theme_constant_override("separation", gap)
	return c


static func row(gap := 20) -> HBoxContainer:
	var c := HBoxContainer.new()
	c.add_theme_constant_override("separation", gap)
	return c


static func picture(texture: Texture2D, size: float, color := Color.WHITE) -> TextureRect:
	var t := TextureRect.new()
	t.texture = texture
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.custom_minimum_size = Vector2(size, size)
	t.modulate = color
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return t


static func field(hint: String, limit: int, text := "") -> LineEdit:
	var f := LineEdit.new()
	f.placeholder_text = hint
	f.max_length = limit
	f.text = text
	f.custom_minimum_size = Vector2(150, 112)
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f.context_menu_enabled = false
	f.add_theme_font_override("font", font(false, 550))
	f.add_theme_font_size_override("font_size", 40)
	f.add_theme_color_override("font_color", IVORY)
	f.add_theme_color_override("font_placeholder_color", Color(MUTED, 0.75))
	f.add_theme_color_override("caret_color", BRASS)
	f.add_theme_color_override("selection_color", Color(BRASS, 0.35))
	f.add_theme_constant_override("caret_width", 4)
	f.add_theme_stylebox_override("normal", box(Color(INK, 0.9), 28, Color(IVORY, 0.14), 2, Vector2(34, 16)))
	f.add_theme_stylebox_override("focus", box(Color(INK, 0.9), 28, BRASS, 3, Vector2(34, 16)))
	return f


static func tint(b: Button, fill: Color, ink: Color) -> void:
	for state in ["normal", "hover", "pressed"]:
		var s: StyleBoxFlat = b.get_theme_stylebox(state)
		s.bg_color = fill.lightened(0.07) if state == "hover" else (fill.darkened(0.14) if state == "pressed" else fill)
	for c in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(c, ink)


static func badge(b: Button, count: int) -> void:
	var old := b.get_node_or_null("badge")
	if old:
		b.remove_child(old)
		old.queue_free()
	if count <= 0:
		return
	var l := label(str(mini(count, 99)), 26, INK, false, 700)
	l.name = "badge"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_stylebox_override("normal", box(BRASS, 22, Color.TRANSPARENT, 0, Vector2(12, 3)))
	l.custom_minimum_size.x = 42
	l.position = Vector2(b.custom_minimum_size.x - 40, -6)
	b.add_child(l)


static func open(sheet: Control) -> void:
	Engine.get_main_loop().get_first_node_in_group("stage").add_child(sheet)


static func toast(text: String) -> void:
	var tree: SceneTree = Engine.get_main_loop()
	var top: Control = tree.get_first_node_in_group("top")
	if text == "" or top == null:
		return
	for old in tree.get_nodes_in_group("toast"):
		old.queue_free()
	var b := PanelContainer.new()
	b.add_to_group("toast")
	b.add_theme_stylebox_override("panel", box(IVORY, 40, Color.TRANSPARENT, 0, Vector2(44, 22), 26))
	var words := label(text, 36, INK, false, 600)
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var room := minf(1100.0, top.get_viewport_rect().size.x - 180.0)
	if words.get_combined_minimum_size().x > room:
		words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		words.custom_minimum_size.x = room
	b.add_child(words)
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(b)
	words.update_minimum_size()
	b.reset_size()
	var v := top.get_viewport_rect().size
	b.position = Vector2((v.x - b.size.x) * 0.5, v.y * 0.40)
	b.modulate.a = 0.0
	var t := b.create_tween()
	t.tween_property(b, "modulate:a", 1.0, 0.15)
	t.tween_interval(maxf(1.7, text.length() * 0.09))
	t.tween_property(b, "modulate:a", 0.0, 0.3)
	t.tween_callback(b.queue_free)


static func safe_margins(view: Vector2) -> Vector4:
	var screen := Vector2(DisplayServer.window_get_size())
	if not (OS.has_feature("mobile")) or screen.x <= 0:
		return Vector4.ZERO
	var r := DisplayServer.get_display_safe_area()
	var k := view / screen
	return Vector4(maxf(r.position.x, 0) * k.x, maxf(r.position.y, 0) * k.y, maxf(screen.x - r.end.x, 0) * k.x, maxf(screen.y - r.end.y, 0) * k.y)
