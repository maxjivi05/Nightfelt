shader_type spatial;
render_mode ambient_light_disabled;
#include "lit.gdshaderinc"

uniform vec3 body_color : source_color = vec3(0.93, 0.89, 0.80);
uniform vec3 pip_color : source_color = vec3(0.05, 0.055, 0.075);
uniform vec3 one_color : source_color = vec3(0.60, 0.07, 0.11);
uniform vec3 ambient : source_color = vec3(0.30, 0.31, 0.36);
instance uniform float glow = 0.0;

varying float face;

void vertex() {
	face = COLOR.r * 8.0;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float pip(vec2 p, vec2 c) {
	return length(p - c);
}

void fragment() {
	int f = int(face + 0.5) + 1;
	vec2 p = UV;
	float d = 9.0;
	float s = 0.46;
	if (f == 1 || f == 3 || f == 5)
		d = min(d, pip(p, vec2(0.0)) - (f == 1 ? 0.07 : 0.0));
	if (f >= 2)
		d = min(d, min(pip(p, vec2(-s, -s)), pip(p, vec2(s, s))));
	if (f >= 4)
		d = min(d, min(pip(p, vec2(s, -s)), pip(p, vec2(-s, s))));
	if (f == 6)
		d = min(d, min(pip(p, vec2(-s, 0.0)), pip(p, vec2(s, 0.0))));
	float r = 0.165;
	float w = max(fwidth(d), 0.001);
	float hole = 1.0 - smoothstep(r - w, r + w, d);
	float rim = hole * smoothstep(0.07, r, d);
	ALBEDO = mix(body_color, f == 1 ? one_color : pip_color, hole) * (1.0 - rim * 0.35);
	ROUGHNESS = mix(0.2, 0.35, hole);
	METALLIC = 0.0;
	rt_uv = SCREEN_UV;
	vec4 info = rt_on > 0.5 ? texture(rt_light, SCREEN_UV) : vec4(1.0);
	vec4 mirror = rt_on > 0.5 ? texture(rt_mirror, SCREEN_UV) : vec4(0.0);
	vec3 bounce = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, NORMAL), 0.0)).xyz;
	vec3 wn = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	float sky = mix(0.45, 1.0, wn.y * 0.5 + 0.5);
	EMISSION = ALBEDO * ambient * 1.25 * sky * mix(0.5, 1.0, pool_light(world_pos)) * info.g;
	EMISSION += mix(room_light(bounce, 0.15) * info.g, mirror.rgb, mirror.a) * env_brdf(vec3(0.045), ROUGHNESS, clamp(dot(NORMAL, VIEW), 0.0, 1.0));
	EMISSION += vec3(1.0, 0.68, 0.25) * glow * (0.10 + 0.9 * pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0));
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= pool_light(world_pos);
		if (rt_on > 0.5)
			vis *= texture(rt_light, rt_uv).r;
	}
	vec3 d;
	vec3 s = brdf(NORMAL, VIEW, LIGHT, ALBEDO, ROUGHNESS, 0.0, 0.0, d);
	DIFFUSE_LIGHT += d * LIGHT_COLOR * vis * 0.3183;
	SPECULAR_LIGHT += s * LIGHT_COLOR * vis * 0.3183;
}
