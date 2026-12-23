class_name Dice3D
extends Node3D

const SIZE := 0.46
const ROUND := SIZE * 0.17

static var _mesh: ArrayMesh
static var _material: ShaderMaterial

var value := 1
var in_hand := false
var body: MeshInstance3D
var _tween: Tween
var _goal := Vector3.INF


static func rotation_for(face: int) -> Quaternion:
	match face:
		1:
			return Quaternion.IDENTITY
		2:
			return Quaternion(Vector3.RIGHT, -PI * 0.5)
		3:
			return Quaternion(Vector3.BACK, PI * 0.5)
		4:
			return Quaternion(Vector3.BACK, -PI * 0.5)
		5:
			return Quaternion(Vector3.RIGHT, PI * 0.5)
	return Quaternion(Vector3.RIGHT, PI)


static func mesh() -> ArrayMesh:
	if _mesh:
		return _mesh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 12
	var r := ROUND
	var h := SIZE * 0.5
	var axes := [
		[Vector3.UP, Vector3.RIGHT, Vector3.BACK], [Vector3.BACK, Vector3.RIGHT, Vector3.DOWN], [Vector3.RIGHT, Vector3.FORWARD, Vector3.DOWN],
		[Vector3.LEFT, Vector3.BACK, Vector3.DOWN], [Vector3.FORWARD, Vector3.LEFT, Vector3.DOWN], [Vector3.DOWN, Vector3.RIGHT, Vector3.FORWARD]]
	var base := 0
	for f in 6:
		var up: Vector3 = axes[f][0]
		var x: Vector3 = axes[f][1]
		var y: Vector3 = axes[f][2]
		for j in n + 1:
			for i in n + 1:
				var u := i / float(n) * 2.0 - 1.0
				var v := j / float(n) * 2.0 - 1.0
				var p := (up + x * u + y * v) * h
				var inner := p.clamp(Vector3.ONE * -(h - r), Vector3.ONE * (h - r))
				var normal := (p - inner).normalized()
				st.set_normal(normal)
				st.set_uv(Vector2(u, v))
				st.set_color(Color(f / 8.0, 0, 0))
				st.add_vertex(inner + normal * r)
		for j in n:
			for i in n:
				var a := base + j * (n + 1) + i
				var b := a + n + 1
				for k in [a, a + 1, b, a + 1, b + 1, b]:
					st.add_index(k)
		base += (n + 1) * (n + 1)
	_mesh = st.commit()
	return _mesh


func _init(world: World) -> void:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = load("res://shaders/dice.gdshader")
		world.add_material(_material)
	body = MeshInstance3D.new()
	body.mesh = mesh()
	body.material_override = _material
	add_child(body)
	add_to_group("traced")


func die_size() -> float:
	return SIZE * 0.5


func die_round() -> float:
	return ROUND


func bound_for(at: Vector3) -> bool:
	return _goal.is_equal_approx(at)


func set_glow(amount: float) -> void:
	body.set_instance_shader_parameter("glow", amount)


func settle(face: int, at: Vector3, turn: float) -> void:
	if _tween:
		_tween.kill()
	value = face
	_goal = at
	transform = Transform3D(Basis(Quaternion(Vector3.UP, turn) * rotation_for(face)), at + Vector3.UP * SIZE * 0.5)


func slide(at: Vector3, time := 0.3, lift := 0.16) -> Tween:
	if _tween:
		_tween.kill()
	_goal = at
	var from := position
	var to := at + Vector3.UP * SIZE * 0.5
	_tween = create_tween()
	_tween.tween_method(func(t: float):
		var e := 1.0 - pow(1.0 - t, 3.0)
		position = from.lerp(to, e) + Vector3.UP * sin(t * PI) * lift
	, 0.0, 1.0, time)
	return _tween


func _strike(fall: float) -> void:
	Sound.play("dice_felt", clampf(fall / 6.0, 0.08, 1.2), global_position)


func throw(from: Vector3, at: Vector3, face: int, turn: float, time: float, rng: RandomNumberGenerator) -> Tween:
	if _tween:
		_tween.kill()
	value = face
	_goal = at
	var last := Quaternion(Vector3.UP, turn) * rotation_for(face)
	var travel := at - from
	var axis := Vector3(travel.z, 0, -travel.x).normalized()
	var spins := rng.randf_range(2.2, 3.4) * TAU
	var wobble := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.6, 0.6), rng.randf_range(-1, 1)).normalized()
	var hops := [0.0, 0.42, 0.70, 0.88, 1.0]
	var heights := [0.9, 0.42, 0.16, 0.04]
	var landed := [0]
	_tween = create_tween()
	_tween.tween_method(func(t: float):
		var run := 1.0 - pow(1.0 - t, 1.7)
		var y := 0.0
		for i in 4:
			if t >= hops[i] and t <= hops[i + 1]:
				var k: float = (t - hops[i]) / (hops[i + 1] - hops[i])
				y = heights[i] * 4.0 * k * (1.0 - k)
				if i == 0:
					y = lerpf(from.y, 0.0, k * k) + 0.25 * sin(k * PI)
				if i > landed[0]:
					landed[0] = i
					_strike((4.0 * heights[i - 1] if i > 1 else 2.0 * from.y + 0.25 * PI) / ((hops[i] - hops[i - 1]) * time))
		var left := pow(1.0 - t, 1.8)
		var q := Quaternion(axis, -spins * left) * Quaternion(wobble, 2.4 * left) * last
		var corner := absf(sin(spins * left * 2.0)) * 0.2 * SIZE * minf(left * 6.0, 1.0)
		transform = Transform3D(Basis(q.normalized()), Vector3(lerpf(from.x, at.x, run), y + SIZE * 0.5 + corner, lerpf(from.z, at.z, run)))
	, 0.0, 1.0, time)
	_tween.tween_callback(func(): _strike(4.0 * heights[3] / ((hops[4] - hops[3]) * time)))
	return _tween
