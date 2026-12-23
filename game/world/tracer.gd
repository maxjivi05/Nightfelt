class_name Tracer
extends Node

const MAX_BOXES := 256
const SETTLE_FRAMES := 90
const PIXEL_CAP: Array[float] = [450000.0, 900000.0, 2000000.0]

enum { OFF, COMPUTE, HARDWARE }

var world: World
var mode := OFF
var quality := 1
var light_texture := Texture2DRD.new()
var mirror_texture := Texture2DRD.new()

var _device: RenderingDevice
var _size := Vector2i.ZERO
var _frame := 0
var _ready_for := -1
var _rids := {}
var _pair := 0
var _previous := Projection.IDENTITY
var _cost := 0.0
var _still := 0
var _seen := 0
var _layout := 0


static func hardware() -> bool:
	var rd := RenderingServer.get_rendering_device()
	return rd != null and rd.has_feature(RenderingDevice.SUPPORTS_RAY_QUERY)


static func supported() -> bool:
	return RenderingServer.get_rendering_device() != null


func _init(owner_world: World) -> void:
	world = owner_world


func _ready() -> void:
	_device = RenderingServer.get_rendering_device()
	for m in world.materials:
		bind(m)
	RenderingServer.frame_pre_draw.connect(_draw)


func bind(m: ShaderMaterial) -> void:
	m.set_shader_parameter("rt_light", light_texture)
	m.set_shader_parameter("rt_mirror", mirror_texture)
	m.set_shader_parameter("rt_on", 1.0 if mode != OFF and _frame >= 2 else 0.0)


func configure(new_mode: int, new_quality: int) -> void:
	if _device == null:
		new_mode = OFF
	if new_mode == HARDWARE and not hardware():
		new_mode = COMPUTE
	mode = new_mode
	quality = new_quality
	_size = Vector2i.ZERO
	if mode == OFF:
		for m in world.materials:
			m.set_shader_parameter("rt_on", 0.0)
		light_texture.texture_rd_rid = RID()
		mirror_texture.texture_rd_rid = RID()
		_release()
	else:
		world.lamp.shadow_enabled = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		light_texture.texture_rd_rid = RID()
		mirror_texture.texture_rd_rid = RID()
		_release()


func _release() -> void:
	if _device == null:
		return
	for k in ["trace_set", "resolve_set_0", "resolve_set_1", "tlas", "blas", "index_array", "vertices", "indices", "trace_pipe", "resolve_pipe",
			"trace_shader", "resolve_shader", "params", "boxes", "sampler", "faces_sampler", "raw_light", "raw_mirror", "pos_0", "pos_1", "light", "mirror", "old_light", "old_mirror"]:
		if _rids.has(k) and _rids[k].is_valid():
			if k.contains("_set") and not _device.uniform_set_is_valid(_rids[k]):
				continue
			_device.free_rid(_rids[k])
	_rids.clear()
	_ready_for = -1


func _texture(format: int) -> RID:
	var f := RDTextureFormat.new()
	f.width = _size.x
	f.height = _size.y
	f.format = format
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return _device.texture_create(f, RDTextureView.new())


func _uniform(type: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u


func _build() -> void:
	light_texture.texture_rd_rid = RID()
	mirror_texture.texture_rd_rid = RID()
	_release()
	var half16 := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	for k in ["raw_light", "raw_mirror", "light", "mirror", "old_light", "old_mirror"]:
		_rids[k] = _texture(half16)
	for k in ["pos_0", "pos_1"]:
		_rids[k] = _texture(half16)
	var s := RDSamplerState.new()
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_rids.sampler = _device.sampler_create(s)
	s.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_rids.faces_sampler = _device.sampler_create(s)
	_rids.params = _device.uniform_buffer_create(224)
	_rids.boxes = _device.storage_buffer_create(MAX_BOXES * 96)
	var file: RDShaderFile = load("res://shaders/trace_hardware.glsl" if mode == HARDWARE else "res://shaders/trace_compute.glsl")
	_rids.trace_shader = _device.shader_create_from_spirv(file.get_spirv())
	_rids.trace_pipe = _device.compute_pipeline_create(_rids.trace_shader)
	_rids.resolve_shader = _device.shader_create_from_spirv(load("res://shaders/resolve.glsl").get_spirv())
	_rids.resolve_pipe = _device.compute_pipeline_create(_rids.resolve_shader)
	if mode == HARDWARE:
		_build_box()
	for i in 2:
		_rids["resolve_set_%d" % i] = _device.uniform_set_create([
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, [_rids.params]),
			_sampled(1, "raw_light"), _sampled(2, "raw_mirror"), _sampled(3, "pos_%d" % i),
			_sampled(4, "old_light"), _sampled(5, "old_mirror"), _sampled(6, "pos_%d" % (1 - i)),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 7, [_rids.light]),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 8, [_rids.mirror]),
		], _rids.resolve_shader, 0)
	_ready_for = mode
	_frame = 0
	_still = 0


func _sampled(binding: int, key: String) -> RDUniform:
	return _uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, binding, [_rids.sampler, _rids[key]])


func _build_box() -> void:
	var points := PackedFloat32Array()
	for i in 8:
		points.append_array([1.0 if i & 1 else -1.0, 1.0 if i & 2 else -1.0, 1.0 if i & 4 else -1.0])
	var index := PackedInt32Array([0, 1, 3, 0, 3, 2, 4, 6, 7, 4, 7, 5, 0, 4, 5, 0, 5, 1, 2, 3, 7, 2, 7, 6, 0, 2, 6, 0, 6, 4, 1, 5, 7, 1, 7, 3])
	var bits := RenderingDevice.BUFFER_CREATION_DEVICE_ADDRESS_BIT | RenderingDevice.BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT
	_rids.vertices = _device.vertex_buffer_create(points.size() * 4, points.to_byte_array(), bits)
	_rids.indices = _device.index_buffer_create(index.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, index.to_byte_array(), false, bits)
	var g := RDAccelerationStructureGeometry.new()
	g.vertex_buffer = _rids.vertices
	g.vertex_count = 8
	g.vertex_stride = 12
	g.vertex_format = RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
	g.index_buffer = _rids.indices
	g.index_count = 36
	_rids.blas = _device.blas_create([g], RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT)
	_device.blas_build(_rids.blas)
	_rids.tlas = _device.tlas_create(MAX_BOXES, RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_BUILD_BIT)


func _floats(a: PackedFloat32Array, t: Projection) -> void:
	for c in [t.x, t.y, t.z, t.w]:
		a.append_array([c.x, c.y, c.z, c.w])


func _draw() -> void:
	if mode == OFF or _device == null or not world.is_inside_tree():
		return
	var view := get_viewport().get_visible_rect().size
	var window := Vector2(get_viewport().size)
	var scale: float = get_viewport().scaling_3d_scale * [0.5, 0.7, 1.0][clampi(quality, 0, 2)]
	scale = minf(scale, sqrt(PIXEL_CAP[clampi(quality, 0, 2)] / maxf(window.x * window.y, 1.0)))
	var want := Vector2i((window * scale).max(Vector2(64, 64)))
	if want != _size or _ready_for != mode:
		_size = want
		_build()
	var camera := world.camera
	var boxes := PackedByteArray()
	var instances: Array[RDAccelerationStructureInstance] = []
	var count := 0
	for node in get_tree().get_nodes_in_group("traced"):
		if count >= MAX_BOXES:
			break
		if not node.is_visible_in_tree() or node.get("in_hand"):
			continue
		var x: Transform3D = node.global_transform
		var die: bool = node.has_method("die_size")
		var size: Vector3 = Vector3.ONE * node.die_size() if die else Vector3(Card3D.SIZE.x * 0.5, 0.004, Card3D.SIZE.y * 0.5)
		var scale_by := x.basis.get_scale().x
		var inv := x.affine_inverse()
		var b := inv.basis
		var o := inv.origin
		var f := PackedFloat32Array([b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y, b.x.z, b.y.z, b.z.z, o.z,
			size.x, size.y, size.z, node.die_round() if die else 0.042, x.origin.x, x.origin.y, x.origin.z, size.length_squared() * scale_by * scale_by])
		boxes.append_array(f.to_byte_array())
		boxes.append_array(PackedInt32Array([0 if die else node.face, 0 if die else node.back, (1 if die else 0) | ((node.get_instance_id() & 1023) << 1), 0 if die else node.deck]).to_byte_array())
		if mode == HARDWARE:
			var i := RDAccelerationStructureInstance.new()
			i.blas = _rids.blas
			i.id = count
			i.hit_sbt_range = 1
			i.transform = x * Transform3D(Basis.from_scale(size), Vector3.ZERO)
			instances.append(i)
		count += 1
	var felt: Color = world.felt.get_shader_parameter("tint").srgb_to_linear()
	var pool: Vector4 = world.felt.get_shader_parameter("pool")
	var mirrors := int(Config.get_value("graphics", "reflections"))
	var layout := hash(boxes)
	if layout != _layout:
		_layout = layout
		world.stir()
	var seen := hash([layout, camera.global_transform, camera.fov, felt, pool, world.half, world.corner, mirrors, world.current_faces().get_rid()])
	_still = _still + 1 if seen == _seen and _frame > 3 else 0
	_seen = seen
	if _still > SETTLE_FRAMES:
		_cost = 0.0
		return
	if count > 0:
		_device.buffer_update(_rids.boxes, 0, boxes.size(), boxes)
	var tan_half := tan(deg_to_rad(camera.fov) * 0.5)
	var p := PackedFloat32Array()
	_floats(p, Projection(camera.global_transform))
	_floats(p, _previous)
	var d := world.lamp.global_transform.basis.z.normalized()
	p.append_array([tan_half * view.x / view.y, tan_half, 0, 0, d.x, d.y, d.z, 0.075,
		world.half.x, world.half.y, world.corner, 1.0 if _still > 6 else 0.0, felt.r, felt.g, felt.b, maxf(0.12 / (1.0 + 0.12 * _still), 0.015), pool.x, pool.y, pool.z, pool.w])
	var bytes := p.to_byte_array()
	bytes.append_array(PackedInt32Array([count, _frame, [1, 2, 4][clampi(quality, 0, 2)], mirrors]).to_byte_array())
	bytes.resize(224)
	_device.buffer_update(_rids.params, 0, bytes.size(), bytes)
	var faces := world.current_faces()
	var backs: Texture = world.card_material.get_shader_parameter("backs")
	var uniforms := [
		_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, [_rids.params]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_rids.boxes]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, [_rids.raw_light]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 3, [_rids.raw_mirror]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 4, [_rids["pos_%d" % _pair]]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 5, [_rids.faces_sampler, RenderingServer.texture_get_rd_texture(faces.get_rid(), true)]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 6, [_rids.faces_sampler, RenderingServer.texture_get_rd_texture(backs.get_rid(), true)]),
	]
	if mode == HARDWARE:
		_device.tlas_build(_rids.tlas, instances)
		uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE, 7, [_rids.tlas]))
	var trace_set := UniformSetCacheRD.get_cache(_rids.trace_shader, 0, uniforms)
	_device.capture_timestamp("rays_begin")
	var groups := Vector2i((_size.x + 7) / 8, (_size.y + 7) / 8)
	var list := _device.compute_list_begin()
	_device.compute_list_bind_compute_pipeline(list, _rids.trace_pipe)
	_device.compute_list_bind_uniform_set(list, trace_set, 0)
	_device.compute_list_dispatch(list, groups.x, groups.y, 1)
	_device.compute_list_add_barrier(list)
	_device.compute_list_bind_compute_pipeline(list, _rids.resolve_pipe)
	_device.compute_list_bind_uniform_set(list, _rids["resolve_set_%d" % _pair], 0)
	_device.compute_list_dispatch(list, groups.x, groups.y, 1)
	_device.compute_list_end()
	var whole := Vector3(_size.x, _size.y, 1)
	_device.texture_copy(_rids.light, _rids.old_light, Vector3.ZERO, Vector3.ZERO, whole, 0, 0, 0, 0)
	_device.texture_copy(_rids.mirror, _rids.old_mirror, Vector3.ZERO, Vector3.ZERO, whole, 0, 0, 0, 0)
	_device.capture_timestamp("rays_end")
	if _frame == 0:
		light_texture = Texture2DRD.new()
		mirror_texture = Texture2DRD.new()
		light_texture.texture_rd_rid = _rids.light
		mirror_texture.texture_rd_rid = _rids.mirror
	if _frame == 2:
		for m in world.materials:
			m.set_shader_parameter("rt_light", null)
			m.set_shader_parameter("rt_mirror", null)
			bind(m)
	_previous = Projection.create_perspective(camera.fov, view.x / view.y, 0.1, 100.0) * Projection(camera.global_transform.affine_inverse())
	_pair = 1 - _pair
	_frame += 1


func cost() -> float:
	if mode == OFF or _device == null:
		return 0.0
	var begin := 0
	for i in _device.get_captured_timestamps_count():
		match _device.get_captured_timestamp_name(i):
			"rays_begin":
				begin = _device.get_captured_timestamp_gpu_time(i)
			"rays_end":
				if begin > 0:
					_cost = lerpf(_cost, (_device.get_captured_timestamp_gpu_time(i) - begin) / 1e6, 0.05)
	return _cost


func dump(path: String) -> void:
	for k in ["raw_light", "raw_mirror", "light", "pos_0"]:
		var im := Image.create_from_data(_size.x, _size.y, false, Image.FORMAT_RGBAH, _device.texture_get_data(_rids[k], 0))
		im.convert(Image.FORMAT_RGBA8)
		im.convert(Image.FORMAT_RGB8)
		im.save_png("%s_%s.png" % [path, k])
