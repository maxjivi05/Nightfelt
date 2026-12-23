shader_type spatial;
render_mode cull_disabled, ambient_light_disabled;
#include "lit.gdshaderinc"

uniform sampler2DArray faces : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray backs : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 ambient : source_color = vec3(0.30, 0.31, 0.36);
uniform vec2 card_size = vec2(0.63, 0.88);

instance uniform float face_layer = 0.0;
instance uniform float back_layer = 0.0;
instance uniform float bend = 0.0;
instance uniform float dim = 0.0;
instance uniform float boost = 0.0;
instance uniform float cover_at = 9.0;
instance uniform vec4 glow : source_color = vec4(0.0);

varying float side;
varying vec2 local;

void vertex() {
	side = COLOR.r;
	local = VERTEX.xz;
	if (abs(bend) > 0.0001) {
		float a = VERTEX.z * bend;
		float s = sin(a);
		float c = cos(a);
		float r = 1.0 / bend;
		float y = VERTEX.y;
		VERTEX.z = s * (r - y);
		VERTEX.y = r - c * (r - y);
		vec3 n = NORMAL;
		NORMAL = vec3(n.x, n.y * c - n.z * s, n.z * c + n.y * -s);
	}
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	bool front = side > 0.75;
	bool rear = side < 0.25;
	vec4 t = front ? texture(faces, vec3(UV, face_layer)) : texture(backs, vec3(UV, back_layer));
	float foil = clamp((1.0 - t.a) * 1.34, 0.0, 1.0);
	vec3 color = t.rgb;
	if (!front && !rear) {
		color = vec3(0.86, 0.83, 0.76);
		foil = 0.0;
	}
	vec2 weave = local * 330.0;
	float fade = clamp(1.0 - length(fwidth(weave)) * 0.55, 0.0, 1.0);
	vec2 tilt = vec2(cos(weave.x) * step(0.0, sin(weave.y)), cos(weave.y) * step(0.0, -sin(weave.x))) * 0.03 * fade * (1.0 - foil) * (1.0 - boost);
	vec3 n = NORMAL;
	n = normalize(n + (VIEW_MATRIX * MODEL_MATRIX * vec4(tilt.x, 0.0, tilt.y, 0.0)).xyz);
	NORMAL = n;
	ALBEDO = mix(color, color * vec3(1.12, 1.02, 0.82), foil) * (1.0 - dim * 0.55);
	if (boost > 0.5 && front) {
		float gap = cover_at - local.x;
		float shade = exp(-max(gap, 0.0) * 34.0) * 0.55 + exp(-max(gap, 0.0) * 9.0) * 0.22;
		float rim = smoothstep(card_size.x * 0.5 - 0.007, card_size.x * 0.5, abs(local.x));
		ALBEDO *= 1.0 - clamp(shade + rim * 0.22, 0.0, 0.75);
	}
	if (boost < 0.5 && side > 0.75) {
		vec2 brink = card_size * 0.5 - abs(local);
		float line = max(fwidth(local.x), fwidth(local.y));
		ALBEDO *= 1.0 - 0.38 * (1.0 - smoothstep(0.004, 0.004 + line * 1.5, min(brink.x, brink.y)));
	}
	METALLIC = foil * 0.92;
	ROUGHNESS = mix(0.5, 0.27, foil);
	SPECULAR = 0.5;
	vec4 mirror = vec4(0.0);
	vec2 info = vec2(1.0);
	if (boost < 0.5)
		info = traced(SCREEN_UV, 1.0, length(VERTEX), mirror);
	rt_shade = info.r;
	float ao = info.g;
	vec3 amb = mix(ambient * mix(0.55, 1.0, pool_light(world_pos)), vec3(0.84, 0.82, 0.80), boost) * ao;
	EMISSION = ALBEDO * (1.0 - METALLIC) * amb;
	vec3 spec = env_brdf(mix(vec3(0.04), ALBEDO, METALLIC), ROUGHNESS, clamp(dot(n, VIEW), 0.0, 1.0));
	vec3 bounce = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, n), 0.0)).xyz;
	EMISSION += mix(room_light(bounce, ROUGHNESS) * ao, mirror.rgb, mirror.a) * spec * mix(mix(0.45, 0.12, boost), 1.0, METALLIC);
	vec2 q = abs(local) - card_size * 0.5 + 0.05;
	float edge = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.05;
	float ring = smoothstep(-0.028, -0.002, edge);
	EMISSION += glow.rgb * glow.a * ring * 1.5;
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= mix(pool_light(world_pos), 0.0, boost);
		vis *= rt_shade;
	}
	vec3 d;
	vec3 s = brdf(NORMAL, VIEW, LIGHT, ALBEDO, ROUGHNESS, METALLIC, 0.0, d);
	DIFFUSE_LIGHT += d * LIGHT_COLOR * vis * 0.3183;
	SPECULAR_LIGHT += s * LIGHT_COLOR * vis * mix(mix(0.12, 0.03, boost), 0.3183, METALLIC);
}
