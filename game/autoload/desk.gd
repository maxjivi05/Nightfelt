extends Node

signal framed

const SMALLEST := Vector2i(640, 480)
const MOVES := ["ui_left", "ui_right", "ui_up", "ui_down", "ui_accept", "ui_focus_next", "ui_focus_prev"]

var keys := false
var _fixed := false
var _place := Timer.new()
var _scope: Node
var _index := -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_viewport().gui_focus_changed.connect(_on_focus)
	if not windowed():
		return
	_place.one_shot = true
	_place.wait_time = 0.6
	_place.timeout.connect(_remember)
	add_child(_place)
	var w := get_window()
	w.min_size = SMALLEST
	_fixed = w.size != Vector2i(ProjectSettings.get_setting("display/window/size/window_width_override"), ProjectSettings.get_setting("display/window/size/window_height_override")) or w.mode != Window.MODE_WINDOWED
	if not _fixed:
		_restore()
	w.size_changed.connect(func():
		framed.emit()
		_place.start())


static func windowed() -> bool:
	return OS.has_feature("pc") and DisplayServer.get_name() != "headless"


func full() -> bool:
	return windowed() and get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]


func set_full(on: bool) -> void:
	if not windowed() or on == full():
		return
	get_window().mode = Window.MODE_FULLSCREEN if on else Window.MODE_WINDOWED
	if not on:
		_restore(false)
	Config.data.window.full = int(on)
	Config.save()
	framed.emit()


func _restore(modes := true) -> void:
	var w := get_window()
	var saved: Dictionary = Config.data.window
	var room := DisplayServer.screen_get_usable_rect(w.current_screen)
	var size := Vector2i(int(saved.width), int(saved.height))
	if size.x < SMALLEST.x or size.y < SMALLEST.y:
		size = Vector2i(mini(int(room.size.y * 0.8 * 16.0 / 9.0), int(room.size.x * 0.9)), int(room.size.y * 0.8))
	size = size.min(room.size).max(SMALLEST)
	var at := Vector2i(int(saved.x), int(saved.y))
	var seen := false
	for s in DisplayServer.get_screen_count():
		var part := DisplayServer.screen_get_usable_rect(s).intersection(Rect2i(at, size))
		seen = seen or part.size.x > 200 and part.size.y > 200
	w.size = size
	w.position = at if int(saved.placed) and seen else room.position + (room.size - size) / 2
	if not modes:
		return
	if int(saved.full):
		w.mode = Window.MODE_FULLSCREEN
	elif int(saved.wide):
		w.mode = Window.MODE_MAXIMIZED


func _remember() -> void:
	var w := get_window()
	if _fixed or w.mode == Window.MODE_MINIMIZED or full():
		return
	var saved: Dictionary = Config.data.window
	saved.wide = int(w.mode == Window.MODE_MAXIMIZED)
	if not saved.wide:
		saved.merge({"width": w.size.x, "height": w.size.y, "x": w.position.x, "y": w.position.y, "placed": 1}, true)
	Config.save()


func _notification(what: int) -> void:
	if not is_inside_tree() or not windowed():
		return
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_pace()
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_pace()
		NOTIFICATION_WM_CLOSE_REQUEST:
			_remember()


func _pace() -> void:
	var want := int(Config.get_value("graphics", "fps"))
	if get_window().mode == Window.MODE_MINIMIZED:
		want = 10
	elif not get_window().has_focus():
		want = mini(want, 30) if want > 0 else 30
	Engine.max_fps = want


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_F11 or event.keycode in [KEY_ENTER, KEY_KP_ENTER] and event.alt_pressed:
			set_full(not full())
			get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseButton or event is InputEventScreenTouch or event is InputEventMouseMotion and event.relative.length() > 3.0:
		if keys:
			keys = false
			var owner := get_viewport().gui_get_focus_owner()
			if owner and not (owner is LineEdit or owner is TextEdit):
				owner.release_focus()
		return
	if event is InputEventJoypadMotion and absf(event.axis_value) < 0.5:
		return
	for m in MOVES:
		if event.is_action_pressed(m, true):
			keys = true
			if _settle():
				get_viewport().set_input_as_handled()
			return


func _process(_delta: float) -> void:
	if keys:
		_settle()


func scope() -> Node:
	var sheets := get_tree().get_nodes_in_group("sheets")
	if not sheets.is_empty():
		return sheets[-1]
	return get_tree().get_first_node_in_group("choices")


func _settle() -> bool:
	var s := scope()
	if s != _scope:
		_scope = s
		_index = -1
	if s == null:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	if owner and s.is_ancestor_of(owner):
		return false
	var stops := _stops(s)
	if stops.is_empty():
		return false
	var at := clampi(_index, 0, stops.size() - 1)
	if _index < 0:
		for i in stops.size():
			if stops[i].has_meta("primary"):
				at = i
				break
	stops[at].grab_focus()
	return true


func _stops(node: Node) -> Array[Control]:
	var out: Array[Control] = []
	for c in node.find_children("*", "Control", true, false):
		if c.focus_mode == Control.FOCUS_ALL and c.is_visible_in_tree() and not (c is BaseButton and c.disabled) and not c.is_queued_for_deletion() and not c is ScrollContainer:
			out.append(c)
	return out


func _on_focus(node: Control) -> void:
	var s := scope()
	if s and s.is_ancestor_of(node):
		_scope = s
		_index = _stops(s).find(node)
	elif s and keys:
		_settle.call_deferred()
