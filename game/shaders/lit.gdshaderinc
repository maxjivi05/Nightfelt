uniform sampler2D rt_light : filter_nearest, repeat_disable, hint_default_white;
uniform sampler2D rt_mirror : filter_nearest, repeat_disable, hint_default_transparent;
uniform float rt_on = 0.0;
uniform vec4 pool = vec4(0.0, 0.0, 5.0, 4.0);
uniform float pool_floor = 0.16;

uniform sampler2D room : source_color, filter_linear_mipmap, repeat_enable;
uniform float room_energy = 0.55;
uniform float room_turn = 0.62;

varying vec3 world_pos;
varying float rt_shade;

vec2 traced(vec2 uv, float kind, float dist, out vec4 mirror) {
	mirror = vec4(0.0);
	if (rt_on < 0.5)
		return vec2(1.0);
	ivec2 size = textureSize(rt_light, 0);
	vec2 at = uv * vec2(size) - 0.5;
	ivec2 base = ivec2(floor(at));
	vec2 f = at - vec2(base);
	vec2 sum = vec2(0.0);
	float total = 0.0;
	for (int i = 0; i < 4; ++i) {
		ivec2 o = ivec2(i & 1, i >> 1);
		ivec2 q = clamp(base + o, ivec2(0), size - 1);
		vec4 l = texelFetch(rt_light, q, 0);
		vec2 side = mix(1.0 - f, f, vec2(o));
		float gap = l.a - dist;
		float w = (side.x * side.y + 1e-3) / (1.0 + gap * gap * 400.0);
		w *= abs(l.b - kind) < 0.5 ? 1.0 : 1e-3;
		sum += l.rg * w;
		mirror += texelFetch(rt_mirror, q, 0) * w;
		total += w;
	}
	mirror /= total;
	return sum / total;
}

float pool_light(vec3 p) {
	vec2 d = (p.xz - pool.xy) / pool.zw;
	float r = dot(d, d);
	return mix(pool_floor, 1.0, exp(-r * 1.15));
}

float ggx(float nh, float a) {
	float a2 = a * a;
	float d = nh * nh * (a2 - 1.0) + 1.0;
	return a2 / (3.14159265 * d * d + 1e-5);
}

vec3 brdf(vec3 n, vec3 v, vec3 l, vec3 albedo, float rough, float metal, float sheen, out vec3 diffuse) {
	float nl = clamp(dot(n, l), 0.0, 1.0);
	float nv = clamp(dot(n, v), 1e-3, 1.0);
	vec3 h = normalize(v + l);
	float nh = clamp(dot(n, h), 0.0, 1.0);
	float vh = clamp(dot(v, h), 0.0, 1.0);
	float a = max(rough * rough, 0.02);
	float k = a * 0.5;
	float g = 0.25 / ((nl * (1.0 - k) + k) * (nv * (1.0 - k) + k));
	vec3 f0 = mix(vec3(0.04), albedo, metal);
	vec3 f = f0 + (1.0 - f0) * pow(1.0 - vh, 5.0);
	diffuse = vec3(nl) * (1.0 - metal);
	vec3 s = f * ggx(nh, a) * g * nl * 3.14159265;
	s += albedo * sheen * pow(1.0 - nv, 3.0) * nl;
	return s;
}

vec3 room_light(vec3 dir, float rough) {
	vec2 uv = vec2(atan(dir.x, -dir.z) * 0.15915494 + 0.5 + room_turn, acos(clamp(dir.y, -1.0, 1.0)) * 0.31830989);
	vec3 c = textureLod(room, uv, sqrt(clamp(rough, 0.0, 1.0)) * 8.0).rgb;
	return min(c, vec3(9.0)) * room_energy;
}

vec3 env_brdf(vec3 f0, float rough, float nv) {
	vec4 r = rough * vec4(-1.0, -0.0275, -0.572, 0.022) + vec4(1.0, 0.0425, 1.04, -0.04);
	float a004 = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
	vec2 ab = vec2(-1.04, 1.04) * a004 + r.zw;
	return f0 * ab.x + ab.y;
}
