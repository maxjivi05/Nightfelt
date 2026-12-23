#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std140) uniform Params {
	mat4 view_to_world;
	mat4 prev_world_to_clip;
	vec4 lens;
	vec4 lamp;
	vec4 table;
	vec4 felt;
	vec4 pool;
	ivec4 counts;
} P;
layout(set = 0, binding = 1) uniform sampler2D now_light;
layout(set = 0, binding = 2) uniform sampler2D now_mirror;
layout(set = 0, binding = 3) uniform sampler2D now_pos;
layout(set = 0, binding = 4) uniform sampler2D old_light;
layout(set = 0, binding = 5) uniform sampler2D old_mirror;
layout(set = 0, binding = 6) uniform sampler2D old_pos;
layout(set = 0, binding = 7, rgba16f) uniform restrict writeonly image2D out_light;
layout(set = 0, binding = 8, rgba16f) uniform restrict writeonly image2D out_mirror;

void main() {
	ivec2 size = imageSize(out_light);
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= size.x || px.y >= size.y)
		return;
	vec4 here = texelFetch(now_pos, px, 0);
	vec4 light = vec4(0.0);
	vec4 mirror = vec4(0.0);
	vec2 low = vec2(1e9);
	vec2 high = vec2(-1e9);
	vec4 mirror_low = vec4(1e9);
	vec4 mirror_high = vec4(-1e9);
	float total = 0.0;
	for (int y = -2; y <= 2; ++y) {
		for (int x = -2; x <= 2; ++x) {
			if (x * x + y * y > 4)
				continue;
			ivec2 q = clamp(px + ivec2(x, y), ivec2(0), size - 1);
			vec4 pos = texelFetch(now_pos, q, 0);
			if (pos.w != here.w || distance(pos.xyz, here.xyz) > 0.22)
				continue;
			float w = exp(-float(x * x + y * y) * 0.22);
			vec4 l = texelFetch(now_light, q, 0);
			vec4 m = texelFetch(now_mirror, q, 0);
			light += l * w;
			mirror += m * w;
			total += w;
			low = min(low, l.xy);
			high = max(high, l.xy);
			mirror_low = min(mirror_low, m);
			mirror_high = max(mirror_high, m);
		}
	}
	light /= total;
	vec2 tag = texelFetch(now_light, px, 0).zw;
	mirror /= total;
	vec2 ndc = (vec2(px) + 0.5) / vec2(size) * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	vec3 ray = normalize(mat3(P.view_to_world) * vec3(ndc * P.lens.xy, -1.0));
	vec4 clip = P.prev_world_to_clip * vec4(P.view_to_world[3].xyz + ray * tag.y, 1.0);
	vec2 uv = clip.xy / clip.w * vec2(0.5, -0.5) + 0.5;
	if (P.counts.y > 0 && here.y > -50.0 && all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
		vec2 at = uv * vec2(size) - 0.5;
		ivec2 base = ivec2(floor(at));
		vec2 f = at - vec2(base);
		vec4 past = vec4(0.0);
		vec4 ghost = vec4(0.0);
		float kept = 0.0;
		for (int i = 0; i < 4; ++i) {
			ivec2 o = ivec2(i & 1, i >> 1);
			ivec2 q = clamp(base + o, ivec2(0), size - 1);
			vec4 there = texelFetch(old_pos, q, 0);
			if (there.w != here.w || distance(there.xyz, here.xyz) > 0.06)
				continue;
			vec2 side = mix(1.0 - f, f, vec2(o));
			float w = side.x * side.y + 1e-4;
			past += texelFetch(old_light, q, 0) * w;
			ghost += texelFetch(old_mirror, q, 0) * w;
			kept += w;
		}
		if (kept > 0.0) {
			past /= kept;
			ghost /= kept;
			if (P.table.w < 0.5) {
				past.xy = clamp(past.xy, mix(light.xy, low, 0.55), mix(light.xy, high, 0.55));
				ghost = clamp(ghost, mirror_low, mirror_high);
			}
			light = mix(past, light, P.felt.w);
			mirror = mix(ghost, mirror, P.felt.w * 1.15);
		}
	}
	imageStore(out_light, px, vec4(light.xy, tag));
	imageStore(out_mirror, px, mirror);
}
