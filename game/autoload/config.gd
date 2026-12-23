extends Node

signal changed(section: String)

const PATH := "user://settings.json"
const SAVES := "user://save.json"
const PROFILES := "user://profiles.json"

const PRESETS := {
	"battery": {"render_scale": 0.7, "msaa": 0, "textures": 0, "filtering": 2, "shadows": 1, "reflections": 0, "bloom": 0, "ray_tracing": 0, "fps": 60},
	"balanced": {"render_scale": 0.85, "msaa": 1, "textures": 0, "filtering": 4, "shadows": 2, "reflections": 1, "bloom": 1, "ray_tracing": 0, "fps": 60},
	"high": {"render_scale": 1.0, "msaa": 1, "textures": 1, "filtering": 8, "shadows": 3, "reflections": 1, "bloom": 1, "ray_tracing": 0, "fps": 60},
	"ultra": {"render_scale": 1.0, "msaa": 2, "textures": 1, "filtering": 16, "shadows": 3, "reflections": 1, "bloom": 1, "ray_tracing": 0, "fps": 120},
}

const FELTS := {
	"midnight": Color("16305f"),
	"moss": Color("1d4a38"),
	"claret": Color("5a1a26"),
	"graphite": Color("34373f"),
	"plum": Color("40264f"),
}

const DEFAULTS := {
	"graphics": {"preset": "balanced", "render_scale": 0.85, "msaa": 1, "textures": 0, "filtering": 4, "shadows": 2, "reflections": 1, "bloom": 1, "ray_tracing": 0, "rt_quality": 1, "fps": 60, "show_fps": 0},
	"table": {"felt": "midnight", "back": 0},
	"play": {"level": 2, "speed": 1, "one_tap": 0, "hints": 1, "sound": 0.8, "ambience": 0.4, "haptics": 1, "clock": 0, "room_clock": 60},
	"games": {},
	"hands": {},
	"stats": {},
	"window": {"full": 0, "wide": 0, "width": 0, "height": 0, "x": 0, "y": 0, "placed": 0},
}

var data := {}
var profiles := {}
var persist := true


func _ready() -> void:
	data = DEFAULTS.duplicate(true)
	var loaded = _read(PATH)
	if loaded is Dictionary:
		for section in data:
			if loaded.get(section) is Dictionary:
				data[section].merge(loaded[section], true)
		if is_zero_approx(float(data.play.sound)) and not loaded.get("play", {}).has("ambience"):
			data.play.ambience = 0.0
	else:
		_first_run()
	var known = _read(PROFILES)
	if known is Dictionary:
		profiles = known


func _first_run() -> void:
	if OS.has_feature("pc"):
		data.graphics.fps = 0
		apply_preset("ultra")
		return
	var memory: int = OS.get_memory_info().get("physical", 0)
	apply_preset("high" if memory > 7_000_000_000 else "balanced")


func get_value(section: String, key: String):
	return data[section].get(key, DEFAULTS[section].get(key))


func put(section: String, key: String, value) -> void:
	data[section][key] = value
	if section == "graphics" and key != "ray_tracing" and PRESETS.battery.has(key):
		data.graphics.preset = "custom"
	save()
	changed.emit(section)


func hand_order(kind: String) -> Dictionary:
	var out := {"by": "rank" if kind == "shanghai" else "suit", "high_first": 1, "trump_first": 1, "suits": [0, 1, 2, 3] if kind == "blackbird" else [2, 3, 0, 1]}
	out.merge(data.hands.get(kind, {}), true)
	return out


func put_hand(kind: String, key: String, value) -> void:
	if not data.hands.has(kind):
		data.hands[kind] = {}
	data.hands[kind][key] = value
	save()
	changed.emit("hands")


func apply_preset(name: String) -> void:
	var g: Dictionary = data.graphics
	var tracing: int = g.ray_tracing
	var free: bool = int(g.fps) == 0
	g.merge(PRESETS[name], true)
	if free and OS.has_feature("pc"):
		g.fps = 0
	g.ray_tracing = tracing
	g.preset = name
	save()
	changed.emit("graphics")


func save() -> void:
	_write(PATH, data)


func profile(game: String, who: String) -> Dictionary:
	return profiles.get(game, {}).get(who, {})


func store_profile(game: String, who: String, value: Dictionary) -> void:
	if not profiles.has(game):
		profiles[game] = {}
	profiles[game][who] = value


func save_profiles() -> void:
	_write(PROFILES, profiles)


func forget_profiles() -> void:
	profiles = {}
	save_profiles()


func save_match(state) -> void:
	if state == null:
		if FileAccess.file_exists(SAVES):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVES))
	else:
		_write(SAVES, state)


func load_match():
	return _read(SAVES)


func _read(path: String):
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _write(path: String, value) -> void:
	if persist:
		store_whole(path, JSON.stringify(value))


static func store_whole(path: String, text: String) -> bool:
	var draft := ProjectSettings.globalize_path(path + ".tmp")
	var f := FileAccess.open(draft, FileAccess.WRITE)
	if f == null:
		return false
	var stored := f.store_string(text)
	f.flush()
	stored = stored and f.get_error() == OK
	f.close()
	if not stored or FileAccess.get_file_as_string(draft) != text:
		DirAccess.remove_absolute(draft)
		return false
	return DirAccess.rename_absolute(draft, ProjectSettings.globalize_path(path)) == OK
