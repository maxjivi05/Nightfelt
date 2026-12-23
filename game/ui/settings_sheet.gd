class_name SettingsSheet
extends Sheet

var _section: VBoxContainer
var _tabs := "graphics"
var _kind := ""


func _init(tab := "graphics") -> void:
	super(tr("Settings"), 980)
	_tabs = tab
	body.add_child(Kit.segments([[tr("Graphics"), "graphics"], [tr("Table"), "table"], [tr("Game"), "play"], [tr("Hands"), "hands"]], tab, _open))
	_section = Kit.column(30)
	body.add_child(_section)
	_open(tab)


func _open(tab: String) -> void:
	_tabs = tab
	for c in _section.get_children():
		_section.remove_child(c)
		c.queue_free()
	match tab:
		"graphics":
			_graphics()
		"table":
			_table()
		"play":
			_play()
		"hands":
			_hands()


func _choice(title: String, section: String, key: String, values: Array, refresh := false) -> void:
	var c := Kit.option(title)
	c.add_child(Kit.segments(values, Config.get_value(section, key), func(v):
		Config.put(section, key, v)
		if refresh:
			_open.call_deferred(_tabs)))
	_section.add_child(c)


func _pick(title: String, values: Array, current, key: String) -> void:
	var c := Kit.option(title)
	c.add_child(Kit.segments(values, current, func(v): _reorder(key, v)))
	_section.add_child(c)


func _reorder(key: String, value) -> void:
	Config.put_hand(_kind, key, value)
	_open.call_deferred("hands")


func _graphics() -> void:
	var g: Dictionary = Config.data.graphics
	if Desk.windowed():
		var w := Kit.option(tr("Display"))
		w.add_child(Kit.segments([[tr("Window"), 0], [tr("Full screen"), 1]], int(Desk.full()), func(v): Desk.set_full(v == 1)))
		_section.add_child(w)
	var c := Kit.option(tr("Quality"))
	c.add_child(Kit.segments([[tr("Battery"), "battery"], [tr("Balanced"), "balanced"], [tr("High"), "high"], [tr("Ultra"), "ultra"]], g.preset, func(v):
		Config.apply_preset(v)
		_open.call_deferred("graphics")))
	_section.add_child(c)
	var modes := [[tr("Off"), 0], [tr("On"), 1]]
	if Tracer.hardware():
		modes = [[tr("Off"), 0], [tr("Compute"), 1], [tr("Hardware"), 2]]
	if Tracer.supported():
		_choice(tr("Ray tracing"), "graphics", "ray_tracing", modes, true)
		if not Tracer.hardware():
			_section.add_child(Kit.paragraph(tr("This device has no ray tracing hardware the game can use, so rays run on the regular GPU. Expect more heat and battery use."), 30))
		if int(g.ray_tracing) > 0:
			_choice(tr("Ray quality"), "graphics", "rt_quality", [[tr("Low"), 0], [tr("Medium"), 1], [tr("High"), 2]])
	_section.add_child(_rule())
	_section.add_child(Kit.label(tr("Advanced"), 46, Kit.IVORY, true, 600))
	_choice(tr("Textures"), "graphics", "textures", [[tr("Standard"), 0], [tr("High"), 1]], true)
	_choice(tr("Texture filtering"), "graphics", "filtering", [[tr("Off"), 0], ["2x", 2], ["4x", 4], ["8x", 8], ["16x", 16]], true)
	_choice(tr("Shadows"), "graphics", "shadows", [[tr("Off"), 0], [tr("Low"), 1], [tr("Medium"), 2], [tr("High"), 3]], true)
	_choice(tr("Reflections"), "graphics", "reflections", [[tr("Off"), 0], [tr("On"), 1]], true)
	_choice(tr("Edge smoothing"), "graphics", "msaa", [[tr("Off"), 0], ["2x", 1], ["4x", 2], ["8x", 3]], true)
	_choice(tr("Resolution"), "graphics", "render_scale", [["60%", 0.6], ["70%", 0.7], ["85%", 0.85], ["100%", 1.0]], true)
	_choice(tr("Glow"), "graphics", "bloom", [[tr("Off"), 0], [tr("On"), 1]], true)
	_choice(tr("Frame rate"), "graphics", "fps", [["30", 30], ["60", 60], ["120", 120]] + ([[tr("Display"), 0]] if Desk.windowed() else []), true)
	_choice(tr("Show frame rate"), "graphics", "show_fps", [[tr("Off"), 0], [tr("On"), 1]])


func _hands() -> void:
	if _kind == "":
		_kind = Games.ORDER[int(Config.data.play.get("last", 0))]
		if _kind == "ten_thousand":
			_kind = Games.ORDER[0]
	var want := Config.hand_order(_kind)
	var kinds := []
	for k in Games.ORDER:
		if k != "ten_thousand":
			kinds.append([tr(Games.title(k)), k])
	_section.add_child(Kit.segments(kinds, _kind, func(k):
		_kind = k
		_open.call_deferred("hands")))
	var preview := HandPreview.new()
	preview.show_hand(_kind, want)
	_section.add_child(preview)
	var bird := _kind == "blackbird"
	_pick(tr("Group by"), [[tr("Color") if bird else tr("Suit"), "suit"], [tr("Value"), "rank"]], want.by, "by")
	_pick(tr("Order"), [[tr("High to low"), 1], [tr("Low to high"), 0]], want.high_first, "high_first")
	if Games.has_trump(_kind):
		_pick(tr("Trump first"), [[tr("On"), 1], [tr("Off"), 0]], want.trump_first, "trump_first")
	var c := Kit.option(tr("Color order") if bird else tr("Suit order"))
	var row := Kit.row(16)
	for i in 4:
		var s := int(want.suits[i])
		var b := Kit.icon_button("menu", tr(Games.suit_name(_kind, s)), 132)
		b.icon = Games.suit_icon(_kind, s)
		for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
			b.add_theme_color_override(state, Games.suit_color(_kind, s))
		b.pressed.connect(func():
			var order: Array = want.suits.duplicate()
			order.remove_at(i)
			order.push_front(s)
			_reorder("suits", order))
		row.add_child(b)
	c.add_child(row)
	_section.add_child(c)


func _rule() -> ColorRect:
	var r := ColorRect.new()
	r.color = Color(Kit.IVORY, 0.12)
	r.custom_minimum_size.y = 2
	return r


func _table() -> void:
	var c := Kit.option(tr("Felt"))
	var row := Kit.row(22)
	for name in Config.FELTS:
		var b := Kit.icon_button("menu", name.capitalize(), 120)
		b.icon = null
		var on: bool = Config.get_value("table", "felt") == name
		for state in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(state, Kit.box(Config.FELTS[name].lightened(0.12), 60, Kit.BRASS if on else Color(Kit.IVORY, 0.2), 6 if on else 2, Vector2(10, 10)))
		b.pressed.connect(func():
			Config.put("table", "felt", name)
			_open.call_deferred("table"))
		row.add_child(b)
	c.add_child(row)
	_section.add_child(c)
	var d := Kit.option(tr("Card back"))
	var backs := Kit.row(22)
	var names := ["midnight", "claret", "moss", "ivory"]
	for i in 4:
		var b := Button.new()
		b.icon = load("res://icons/back_%s.png" % names[i])
		b.expand_icon = true
		b.custom_minimum_size = Vector2(156, 218)
		b.tooltip_text = names[i].capitalize()
		var on: bool = int(Config.get_value("table", "back")) == i
		for state in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(state, Kit.box(Color(Kit.RAISED, 0.6), 20, Kit.BRASS if on else Color.TRANSPARENT, 6, Vector2(12, 12)))
		b.pressed.connect(func():
			Sound.play("tap")
			Config.put("table", "back", i)
			_open.call_deferred("table"))
		backs.add_child(b)
	d.add_child(backs)
	_section.add_child(d)


func _play() -> void:
	var levels := []
	for i in 4:
		levels.append([tr(Games.LEVELS[i]), i])
	_choice(tr("Opponents"), "play", "level", levels)
	_choice(tr("Speed"), "play", "speed", [[tr("Relaxed"), 0], [tr("Normal"), 1], [tr("Fast"), 2]])
	_choice(tr("Playing a card"), "play", "one_tap", [[tr("Tap twice"), 0], [tr("Tap once"), 1]])
	_choice(tr("Turn timer"), "play", "clock", Games.clocks())
	_choice(tr("Hints"), "play", "hints", [[tr("On"), 1], [tr("Off"), 0]])
	var volumes := [[tr("Off"), 0.0], [tr("Low"), 0.4], [tr("Full"), 0.8]]
	_choice(tr("Effects"), "play", "sound", volumes)
	_choice(tr("Ambience"), "play", "ambience", volumes)
	if OS.has_feature("mobile"):
		_choice(tr("Vibration"), "play", "haptics", [[tr("On"), 1], [tr("Off"), 0]])
	_section.add_child(_rule())
	_section.add_child(Kit.paragraph(tr("Opponents remember how you bid and play. That memory stays on this device."), 32))
	var forget := Kit.button(tr("Make them forget me"))
	forget.pressed.connect(func():
		Config.forget_profiles()
		forget.text = tr("Forgotten")
		forget.disabled = true)
	_section.add_child(forget)
	var credits := Kit.button(tr("Credits"))
	credits.pressed.connect(func(): get_parent().add_child(CreditsSheet.new()))
	_section.add_child(credits)
