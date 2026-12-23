class_name Card3D
extends Node3D

const SIZE := Vector2(0.63, 0.88)
const THICK := 0.0045

static var _mesh: ArrayMesh

var id := -1
var face := 0
var back := 0
var deck := 0
var body: MeshInstance3D
var home := Transform3D.IDENTITY
var in_hand := false
var _tween: Tween
var _light: Tween


static func mesh() -> ArrayMesh:
	if _mesh:
		return _mesh
	var rows: Array[float] = []
	var radius := 0.042
	var half := SIZE * 0.5
	for i in 7:
		rows.append(-half.y + radius * (1.0 - cos(i / 6.0 * PI * 0.5)))
	for i in range(1, 12):
		rows.append(lerpf(-half.y + radius, half.y - radius, i / 12.0))
	for i in 7:
		rows.append(half.y - radius * (1.0 - cos((6 - i) / 6.0 * PI * 0.5)))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var width := func(z: float) -> float:
		var d: float = absf(z) - (half.y - radius)
		if d <= 0.0:
			return half.x
		return half.x - radius + sqrt(maxf(radius * radius - d * d, 0.0))
	var columns := 6
	for pass_index in 2:
		var up := pass_index == 0
		var y := THICK * (0.5 if up else -0.5)
		var base := pass_index * rows.size() * (columns + 1)
		for r in rows.size():
			var w: float = width.call(rows[r])
			for c in columns + 1:
				var x := lerpf(-w, w, c / float(columns))
				st.set_normal(Vector3.UP if up else Vector3.DOWN)
				var u := x / SIZE.x + 0.5
				st.set_uv(Vector2(u if up else 1.0 - u, rows[r] / SIZE.y + 0.5))
				st.set_color(Color(1.0 if up else 0.0, 0, 0))
				st.add_vertex(Vector3(x, y, rows[r]))
		for r in rows.size() - 1:
			for c in columns:
				var a := base + r * (columns + 1) + c
				var b := a + columns + 1
				for k in ([a, a + 1, b, a + 1, b + 1, b] if up else [a, b, a + 1, a + 1, b, b + 1]):
					st.add_index(k)
	var start := 2 * rows.size() * (columns + 1)
	for s in 2:
		var sign_x := -1.0 if s == 0 else 1.0
		for r in rows.size():
			var w: float = width.call(rows[r]) * sign_x
			var n := Vector3(sign_x, 0, rows[r] / half.y * 0.4).normalized()
			for y in [THICK * 0.5, -THICK * 0.5]:
				st.set_normal(n)
				st.set_uv(Vector2(0.5, 0.5))
				st.set_color(Color(0.5, 0, 0))
				st.add_vertex(Vector3(w, y, rows[r]))
		for r in rows.size() - 1:
			var a := start + s * rows.size() * 2 + r * 2
			for k in [a, a + 1, a + 2, a + 2, a + 1, a + 3]:
				st.add_index(k)
	_mesh = st.commit()
	return _mesh


func _init() -> void:
	body = MeshInstance3D.new()
	body.mesh = mesh()
	body.extra_cull_margin = 0.6
	add_child(body)
	add_to_group("traced")


func setup(card_id: int, layer: int, back_layer: int, material: Material) -> void:
	id = card_id
	face = layer
	back = back_layer
	body.material_override = material
	body.set_instance_shader_parameter("face_layer", float(layer))
	body.set_instance_shader_parameter("back_layer", float(back))


func set_back(layer: int) -> void:
	back = layer
	body.set_instance_shader_parameter("back_layer", float(back))


func set_glow(color: Color) -> void:
	body.set_instance_shader_parameter("glow", color)


func set_dim(value: float) -> void:
	body.set_instance_shader_parameter("dim", value)


func set_cover(at: float) -> void:
	body.set_instance_shader_parameter("cover_at", at)


func set_held(value: bool) -> void:
	if value != in_hand:
		if _light and _light.is_valid():
			_light.kill()
		if value and is_inside_tree():
			_light = create_tween()
			_light.tween_method(func(v: float): body.set_instance_shader_parameter("boost", v), 0.0, 1.0, 0.4).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
		else:
			body.set_instance_shader_parameter("boost", 1.0 if value else 0.0)
	in_hand = value
	body.layers = 2 if value else 1
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if value else GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func stop() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()


func glide(target: Transform3D, time: float, delay := 0.0, lift := 0.0, spin := 0.0) -> Tween:
	stop()
	home = target
	var from := transform
	var q0 := from.basis.get_rotation_quaternion()
	var q1 := target.basis.get_rotation_quaternion()
	var s0 := from.basis.get_scale().x
	var s1 := target.basis.get_scale().x
	var distance := from.origin.distance_to(target.origin)
	var curve := clampf(distance * 0.16 + lift * 0.4, 0.0, 0.9)
	_tween = create_tween()
	if delay > 0.0:
		_tween.tween_interval(delay)
	_tween.tween_method(func(t: float):
		var e := 1.0 - pow(1.0 - t, 3.0)
		var hop := sin(t * PI)
		var p := from.origin.lerp(target.origin, e)
		p.y += hop * lift
		var q := q0.slerp(q1, e)
		if spin != 0.0:
			q = Quaternion(Vector3.UP, spin * (1.0 - e)) * q
		transform = Transform3D(Basis(q).scaled(Vector3.ONE * lerpf(s0, s1, e)), p)
		body.set_instance_shader_parameter("bend", curve * hop * (1.0 - t))
	, 0.0, 1.0, maxf(time, 0.01))
	return _tween
