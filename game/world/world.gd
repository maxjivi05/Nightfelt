class_name World
extends Node3D

signal framed

const LAMP_DIR := Vector3(-0.42, 0.86, -0.36)
const RIM := 0.77
const FOV := 30.0

var camera: Camera3D
var lamp: DirectionalLight3D
var hand_light: OmniLight3D
var environment: Environment
var half := Vector2(5.2, 3.0)
var corner := 1.4
var portrait := false
var card_material: ShaderMaterial
var bird_material: ShaderMaterial
var cover_material: ShaderMaterial
var felt: ShaderMaterial
var walnut: ShaderMaterial
var brass: ShaderMaterial
var dice_material: ShaderMaterial
var floor_material: ShaderMaterial
var materials: Array[ShaderMaterial] = []
var deck_material: ShaderMaterial
var tracer: Tracer

var _table: Node3D
var _view := Vector2(1080, 1920)
var _awake := 3.0
var _pace := 1.0
var _drift := 0.0
var _camera_home := Transform3D.IDENTITY
var _textures := -1


func _ready() -> void:
	_make_materials()
	_make_environment()
	camera = Camera3D.new()
	camera.fov = FOV
	camera.near = 0.2
	camera.far = 60.0
	add_child(camera)
	tracer = Tracer.new(self)
	add_child(tracer)
	Config.changed.connect(_on_config)
	apply_graphics()
	apply_theme()


func _on_config(section: String) -> void:
	if section == "graphics":
		apply_graphics()
	elif section == "table":
		apply_theme()


func _surface(params: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/surface.gdshader")
	for k in params:
		m.set_shader_parameter(k, params[k])
	materials.append(m)
	return m


func _make_materials() -> void:
	felt = _surface({"uv_scale": 0.42, "normal_strength": 1.6, "rough_low": 0.78, "rough_high": 1.0, "sheen": 0.55, "reflect_scale": 0.25})
	walnut = _surface({"uv_scale": 0.30, "normal_strength": 0.25, "rough_low": 0.26, "rough_high": 0.46, "coat": 0.9, "tint": Color(0.92, 0.84, 0.80)})
	brass = _surface({"uv_scale": 1.0, "normal_strength": 0.0, "rough_low": 0.24, "rough_high": 0.24, "metal": 1.0, "tint": Color(0.86, 0.66, 0.34)})
	floor_material = _surface({"uv_scale": 0.12, "normal_strength": 0.4, "rough_low": 0.35, "rough_high": 0.6, "tint": Color(0.10, 0.075, 0.07), "reflect_scale": 0.3})
	dice_material = ShaderMaterial.new()
	var cards := load("res://shaders/card.gdshader")
	card_material = ShaderMaterial.new()
	bird_material = ShaderMaterial.new()
	cover_material = ShaderMaterial.new()
	for m in [card_material, bird_material, cover_material]:
		m.shader = cards
		materials.append(m)
	deck_material = card_material
	for m in materials:
		m.set_shader_parameter("room", load("res://textures/room.hdr"))


func add_material(m: ShaderMaterial) -> void:
	materials.append(m)
	m.set_shader_parameter("room", load("res://textures/room.hdr"))
	m.set_shader_parameter("pool", felt.get_shader_parameter("pool"))
	if tracer:
		tracer.bind(m)


func _load_textures(level: int) -> void:
	if _textures == level:
		return
	_textures = level
	var tag := "hi" if level > 0 else "std"
	var t := func(n: String): return load("res://textures/%s_%s.png" % [n, tag])
	felt.set_shader_parameter("albedo_map", t.call("felt"))
	felt.set_shader_parameter("normal_map", t.call("felt_normal"))
	for m in [walnut, floor_material]:
		m.set_shader_parameter("albedo_map", t.call("walnut"))
		m.set_shader_parameter("normal_map", t.call("walnut_normal"))
	card_material.set_shader_parameter("faces", t.call("standard"))
	bird_material.set_shader_parameter("faces", t.call("blackbird"))
	cover_material.set_shader_parameter("faces", t.call("covers"))
	for m in [card_material, bird_material, cover_material]:
		m.set_shader_parameter("backs", t.call("backs"))


func _make_environment() -> void:
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.012, 0.012, 0.016)
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_exposure = 1.0
	environment.tonemap_white = 2.4
	environment.glow_intensity = 0.55
	environment.glow_strength = 0.9
	environment.glow_bloom = 0.03
	environment.glow_hdr_threshold = 1.15
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	var we := WorldEnvironment.new()
	we.environment = environment
	add_child(we)
	lamp = DirectionalLight3D.new()
	lamp.light_color = Color(1.0, 0.85, 0.66)
	lamp.light_energy = 2.15
	lamp.look_at_from_position(LAMP_DIR * 10.0, Vector3.ZERO, Vector3(0, 0, -1))
	lamp.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	lamp.shadow_bias = 0.02
	lamp.shadow_normal_bias = 0.4
	lamp.light_cull_mask = 1 | 2
	add_child(lamp)
	hand_light = OmniLight3D.new()
	hand_light.light_color = Color(1.0, 0.93, 0.84)
	hand_light.light_cull_mask = 2
	hand_light.omni_range = 9.0
	hand_light.omni_attenuation = 0.6
	hand_light.light_energy = 1.5
	hand_light.light_specular = 1.0
	add_child(hand_light)


func apply_graphics() -> void:
	var g: Dictionary = Config.data.graphics
	var vp := get_viewport()
	vp.scaling_3d_scale = clampf(g.render_scale, 0.5, 1.0)
	vp.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X][clampi(g.msaa, 0, 3)]
	vp.anisotropic_filtering_level = {0: 0, 2: 1, 4: 2, 8: 3, 16: 4}.get(int(g.filtering), 2)
	Engine.max_fps = int(g.fps)
	_load_textures(int(g.textures))
	var s := int(g.shadows)
	lamp.shadow_enabled = s > 0
	RenderingServer.directional_shadow_atlas_set_size([512, 1024, 2048, 4096][s], false)
	RenderingServer.directional_soft_shadow_filter_set_quality([
		RenderingServer.SHADOW_QUALITY_HARD, RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW,
		RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_HIGH][s])
	lamp.shadow_blur = 1.6 if s > 1 else 1.0
	environment.glow_enabled = int(g.bloom) > 0
	for m in materials:
		m.set_shader_parameter("room_energy", 0.6 if int(g.reflections) > 0 else 0.0)
	if tracer:
		tracer.configure(int(g.ray_tracing), int(g.rt_quality))


func current_faces() -> Texture:
	return deck_material.get_shader_parameter("faces")


func apply_theme() -> void:
	var tint: Color = Config.FELTS.get(Config.get_value("table", "felt"), Config.FELTS.midnight)
	felt.set_shader_parameter("tint", tint)


func frame(view: Vector2, table_only := false) -> void:
	_view = view
	portrait = view.y * 1.2 > view.x
	var aspect := view.x / view.y
	if portrait:
		half = Vector2(3.15, clampf(3.15 / aspect * 0.70, 3.5, 5.0))
		corner = 1.25
	else:
		half = Vector2(clampf(3.0 * aspect * 0.98, 4.2, 6.3), 3.05)
		corner = 1.5
	_build_table()
	for m in materials:
		m.set_shader_parameter("pool", Vector4(0, 0.0, half.x * 0.92, half.y * 0.98))
	floor_material.set_shader_parameter("pool_floor", 0.03)
	floor_material.set_shader_parameter("above", Vector4(half.x + RIM, half.y + RIM, corner + RIM, 1.0))
	floor_material.set_shader_parameter("lamp_way", LAMP_DIR.normalized())
	felt.set_shader_parameter("inlay", Vector4(half.x - 0.42, half.y - 0.42, corner - 0.36, 1.0))
	var pitch := deg_to_rad(66.0 if portrait else 58.0)
	var vertical := tan(deg_to_rad(FOV) * 0.5)
	var wide := (half.x + (0.34 if portrait else 1.0)) / (vertical * aspect)
	var tall := (half.y * sin(pitch) + (1.15 if portrait else 0.9)) / vertical * (0.98 if portrait else 1.02)
	var distance := maxf(wide, tall)
	var target := Vector3(0, 0, half.y * (0.16 if portrait else 0.24))
	var at := target + Vector3(0, sin(pitch), cos(pitch)) * distance
	_camera_home = Transform3D(Basis.IDENTITY, at).looking_at(target, Vector3.UP)
	camera.transform = _camera_home
	camera.far = distance + 30.0
	lamp.directional_shadow_max_distance = distance + half.y * 1.6
	hand_light.position = camera.position + Vector3(-1.2, 0.4, -0.4)
	framed.emit()


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventMouseButton or event is InputEventScreenDrag:
		stir()


func stir() -> void:
	_awake = 3.0


func _process(delta: float) -> void:
	_awake = maxf(_awake - delta, 0.0)
	var resting := tracer != null and tracer.mode != Tracer.OFF and _awake <= 0.0
	_pace = move_toward(_pace, 0.0 if resting else 1.0, delta * 0.6)
	_drift += delta * _pace
	var sway := Vector3(sin(_drift * 0.21) * 0.035, sin(_drift * 0.17) * 0.02, 0.0)
	camera.transform = _camera_home.translated_local(sway)


func still() -> void:
	set_process(false)
	camera.transform = _camera_home


func ray_point(screen: Vector2, height := 0.0) -> Vector3:
	var o := camera.project_ray_origin(screen)
	var d := camera.project_ray_normal(screen)
	return o + d * ((height - o.y) / d.y)


func pixels_per_unit(distance: float) -> float:
	return _view.y / (2.0 * tan(deg_to_rad(FOV) * 0.5) * distance)


func hold_transform(screen: Vector2, card_width: float, tilt: float, order: float) -> Transform3D:
	var distance := _view.y * Card3D.SIZE.x / (2.0 * tan(deg_to_rad(FOV) * 0.5) * card_width)
	distance -= order * 0.006
	var o := _camera_home
	var v := Vector2(screen.x / _view.x * 2.0 - 1.0, 1.0 - screen.y / _view.y * 2.0)
	var t := tan(deg_to_rad(FOV) * 0.5)
	var local := Vector3(v.x * t * _view.x / _view.y, v.y * t, -1.0) * distance
	var b := o.basis * Basis(Vector3.RIGHT, PI * 0.5)
	b = b * Basis(Vector3.UP, -tilt)
	return Transform3D(b, o * local)


func _outline(offset: float, segments := 14) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var r := maxf(corner + offset, 0.02)
	var inner := half + Vector2(offset, offset) - Vector2(r, r)
	for q in 4:
		var c := Vector2(inner.x if q in [0, 3] else -inner.x, inner.y if q in [0, 1] else -inner.y)
		for i in segments + 1:
			var a := (q + i / float(segments)) * PI * 0.5
			pts.append(c + Vector2(cos(a), sin(a)) * r)
	return pts


func _loft(profile: Array, material: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array[PackedVector2Array] = []
	for p in profile:
		rings.append(_outline(p.x))
	var n := rings[0].size()
	var along := PackedFloat32Array([0.0])
	for i in n:
		along.append(along[i] + rings[0][i].distance_to(rings[0][(i + 1) % n]))
	var repeat: float = material.get_shader_parameter("uv_scale") if material.get_shader_parameter("uv_scale") else 0.4
	var fit := maxf(roundf(along[n] * repeat), 1.0) / (along[n] * repeat)
	var across := 0.0
	for k in profile.size():
		if k > 0:
			across += Vector2(profile[k].x, profile[k].y).distance_to(Vector2(profile[k - 1].x, profile[k - 1].y))
		var a: Vector2 = profile[maxi(k - 1, 0)]
		var b: Vector2 = profile[mini(k + 1, profile.size() - 1)]
		var slope := (b - a).normalized()
		for i in n + 1:
			var j := i % n
			var angle := (floorf(j / 15.0) + (j % 15) / 14.0) * PI * 0.5
			var out := Vector2(cos(angle), sin(angle))
			st.set_normal(Vector3(-slope.y * out.x, slope.x, -slope.y * out.y).normalized())
			st.set_uv(Vector2(along[i] * fit, across))
			st.set_tangent(Plane(Vector3(-out.y, 0, out.x), 1.0))
			st.add_vertex(Vector3(rings[k][j].x, profile[k].y, rings[k][j].y))
	for k in profile.size() - 1:
		for i in n:
			var a := k * (n + 1) + i
			var b := a + n + 1
			for v in [a, b, a + 1, a + 1, b, b + 1]:
				st.add_index(v)
	var m := MeshInstance3D.new()
	m.mesh = st.commit()
	m.material_override = material
	_table.add_child(m)
	return m


func _plate(offset: float, y: float, material: Material) -> void:
	var pts := _outline(offset)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	st.set_tangent(Plane(Vector3.RIGHT, 1.0))
	st.set_uv(Vector2.ZERO)
	st.add_vertex(Vector3(0, y, 0))
	for p in pts:
		st.set_normal(Vector3.UP)
		st.set_tangent(Plane(Vector3.RIGHT, 1.0))
		st.set_uv(p)
		st.add_vertex(Vector3(p.x, y, p.y))
	for i in pts.size():
		st.add_index(0)
		st.add_index(1 + i)
		st.add_index(1 + (i + 1) % pts.size())
	var m := MeshInstance3D.new()
	m.mesh = st.commit()
	m.material_override = material
	_table.add_child(m)


func _bead(center: float, y: float, radius: float) -> Array:
	var out := []
	for i in 9:
		var a := PI - i / 8.0 * PI
		out.append(Vector2(center + cos(a) * radius, y + sin(a) * radius))
	return out


func _build_table() -> void:
	if _table:
		_table.queue_free()
	_table = Node3D.new()
	add_child(_table)
	_plate(0.03, 0.0, felt)
	_loft(_bead(0.045, 0.0, 0.045), brass)
	var rail := [Vector2(0.09, 0.0), Vector2(0.10, 0.05), Vector2(0.13, 0.09), Vector2(0.18, 0.115), Vector2(0.26, 0.128), Vector2(0.40, 0.132), Vector2(0.54, 0.128),
		Vector2(0.64, 0.112), Vector2(0.71, 0.08), Vector2(0.75, 0.03), Vector2(0.77, -0.05), Vector2(0.76, -0.2), Vector2(0.70, -0.5)]
	_loft(rail, walnut)
	_loft(_bead(0.40, 0.126, 0.018), brass)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60, 60)
	ground.mesh = plane
	ground.position.y = -3.2
	var st := SurfaceTool.new()
	st.create_from(plane, 0)
	st.generate_tangents()
	ground.mesh = st.commit()
	ground.material_override = floor_material
	floor_material.set_shader_parameter("uv_scale", 9.0)
	_table.add_child(ground)
