shader_type spatial;
render_mode ambient_light_disabled;
#include "lit.gdshaderinc"

uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 ambient : source_color = vec3(0.30, 0.31, 0.36);
uniform float uv_scale = 0.4;
uniform float normal_strength = 0.6;
uniform float rough_low = 0.3;
uniform float rough_high = 0.6;
uniform float metal = 0.0;
uniform float sheen = 0.0;
uniform float coat = 0.0;
uniform float reflect_scale = 1.0;
uniform vec4 inlay = vec4(0.0);
uniform vec3 inlay_color : source_color = vec3(0.75, 0.56, 0.24);

uniform vec4 above = vec4(0.0);
uniform vec3 lamp_way = vec3(0.0, 1.0, 0.0);

varying vec3 world_n;
varying float floor_shade;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_n = NORMAL;
}

float round_box(vec2 p, vec2 b, float r) {
	vec2 q = abs(p) - b + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec4 t = texture(albedo_map, uv);
	vec3 color = t.rgb * tint;
	float rough = mix(rough_low, rough_high, t.a);
	float m = metal;
	NORMAL_MAP = texture(normal_map, uv).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	if (inlay.w > 0.0) {
		float d = abs(round_box(world_pos.xz, inlay.xy, inlay.z));
		float d2 = abs(round_box(world_pos.xz, inlay.xy - 0.085, max(inlay.z - 0.085, 0.01)));
		float w = max(fwidth(d), 0.0008);
		float line = 1.0 - smoothstep(0.013 - w, 0.013 + w, d);
		line = max(line, 0.7 * (1.0 - smoothstep(0.004 - w, 0.004 + w, d2)));
		float thread = 0.75 + 0.25 * sin((world_pos.x + world_pos.z) * 160.0);
		color = mix(color, inlay_color * thread, line * 0.8);
		rough = mix(rough, 0.45, line);
		m = mix(m, 0.55, line);
	}
	vec3 bend = fwidth(NORMAL);
	rough = sqrt(min(rough * rough + min(dot(bend, bend) * 0.5, 0.2), 1.0));
	ALBEDO = color;
	METALLIC = m;
	ROUGHNESS = rough;
	SPECULAR = 0.5 * reflect_scale;
	vec4 mirror;
	vec2 info = traced(SCREEN_UV, 0.0, length(VERTEX), mirror);
	rt_shade = info.r;
	floor_shade = 1.0;
	if (above.w > 0.0) {
		vec2 cast = world_pos.xz - lamp_way.xz * world_pos.y / lamp_way.y;
		floor_shade = mix(0.12, 1.0, smoothstep(-0.9, 0.7, round_box(cast, above.xy, above.z)));
		info.g = mix(0.45, 1.0, smoothstep(-1.4, 1.2, round_box(world_pos.xz, above.xy, above.z)));
	}
	EMISSION = color * (1.0 - m) * ambient * mix(0.35, 1.0, pool_light(world_pos)) * info.g;
	vec3 n = NORMAL;
	float nv = clamp(dot(n, VIEW), 0.0, 1.0);
	vec3 bounce = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, n), 0.0)).xyz;
	float crisp = 1.0 - smoothstep(0.45, 0.85, rough);
	EMISSION += mix(room_light(bounce, rough) * info.g, mirror.rgb, mirror.a * crisp) * env_brdf(mix(vec3(0.04), color, m), rough, nv) * reflect_scale;
	if (coat > 0.0) {
		float f = 0.04 + 0.96 * pow(1.0 - nv, 5.0);
		EMISSION += mix(room_light(bounce, 0.1) * info.g, mirror.rgb, mirror.a) * f * coat;
	}
}

void light() {
	float vis = above.w > 0.0 ? floor_shade : ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= pool_light(world_pos);
		vis *= rt_shade;
	}
	vec3 d;
	vec3 s = brdf(NORMAL, VIEW, LIGHT, ALBEDO, ROUGHNESS, METALLIC, sheen, d);
	if (coat > 0.0) {
		vec3 unused;
		s += brdf(NORMAL, VIEW, LIGHT, vec3(0.0), 0.16, 0.0, 0.0, unused) * coat;
	}
	DIFFUSE_LIGHT += d * LIGHT_COLOR * vis * 0.3183;
	SPECULAR_LIGHT += s * LIGHT_COLOR * vis * 0.3183;
}
