// Experimental screen-space ambient occlusion (Options; GameSettings
// .ambient_occlusion). Not in the original. Godot's own SSAO is Forward+ only,
// so this runs in the Compatibility renderer as a full-screen quad: it rebuilds
// view-space positions and normals from the depth buffer, tests a rotated
// hemisphere of samples around each pixel, and multiplies the frame by the
// result (blend_mul). It draws early in the transparent pass (render priority
// set by the interpreter), so water passes and 3D labels drawn after it are
// not darkened.
shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled, shadows_disabled;
// Characters write stencil 1 (interpreter ACTOR_STENCIL_REF): their low-poly
// meshes would facet under depth-derived normals, so they get no AO.
stencil_mode read, compare_not_equal, 1;

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform float radius = 0.12;       // view-space units (the interpreter scales it to the scene)
uniform float intensity = 1.5;
uniform float bias = 0.006;        // the interpreter sets 5% of the radius
uniform int sample_count = 16;
// Debug: 1 = flat grey (quad coverage), 2 = view depth bands, 3 = normals.
uniform int debug_view = 0;

void vertex() {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
#else
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
#endif
}

bool is_far(float depth) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	return depth >= 0.99999;
#else
	return depth <= 0.00001;
#endif
}

vec3 view_position(vec2 uv, float depth, mat4 inv_projection) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 ndc = vec4(vec3(uv, depth) * 2.0 - 1.0, 1.0);
#else
	vec4 ndc = vec4(uv * 2.0 - 1.0, depth, 1.0);
#endif
	vec4 v = inv_projection * ndc;
	return v.xyz / v.w;
}

// (Depth reads stay in fragment(): the Compatibility renderer declares the
// depth buffer after user helper functions.)
void fragment() {
	vec2 uv = SCREEN_UV;
	float depth = texture(depth_texture, uv).r;
	if (debug_view == 1) {
		ALBEDO = vec3(0.5);
	} else if (debug_view == 2) {
		ALBEDO = vec3(fract(-view_position(uv, depth, INV_PROJECTION_MATRIX).z * 4.0));
	} else if (is_far(depth)) {
		ALBEDO = vec3(1.0);
	} else {
		vec3 p = view_position(uv, depth, INV_PROJECTION_MATRIX);
		// Normal from the neighbour on each axis with the smaller depth step
		// (keeps silhouettes from smearing).
		vec2 texel = 1.0 / vec2(textureSize(depth_texture, 0));
		vec2 uv_r = uv + vec2(texel.x, 0.0);
		vec2 uv_l = uv - vec2(texel.x, 0.0);
		vec2 uv_u = uv + vec2(0.0, texel.y);
		vec2 uv_d = uv - vec2(0.0, texel.y);
		vec3 pr = view_position(uv_r, texture(depth_texture, uv_r).r, INV_PROJECTION_MATRIX);
		vec3 pl = view_position(uv_l, texture(depth_texture, uv_l).r, INV_PROJECTION_MATRIX);
		vec3 pu = view_position(uv_u, texture(depth_texture, uv_u).r, INV_PROJECTION_MATRIX);
		vec3 pd = view_position(uv_d, texture(depth_texture, uv_d).r, INV_PROJECTION_MATRIX);
		vec3 dx = abs(pr.z - p.z) < abs(p.z - pl.z) ? pr - p : p - pl;
		vec3 dy = abs(pu.z - p.z) < abs(p.z - pd.z) ? pu - p : p - pd;
		vec3 n = normalize(cross(dx, dy));
		if (dot(n, -p) < 0.0) {
			n = -n;
		}
		// Per-pixel rotation from a 4x4 interleaved pattern (regular, not noisy).
		ivec2 cell = ivec2(FRAGCOORD.xy) % 4;
		float rotation = float(cell.x * 4 + cell.y) * (6.2831853 / 16.0) + float(cell.y) * 0.39;
		vec3 helper = abs(n.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
		vec3 t = normalize(cross(helper, n));
		vec3 b = cross(n, t);
		float occlusion = 0.0;
		int count = max(sample_count, 1);
		for (int i = 0; i < count; i++) {
			float f = (float(i) + 0.5) / float(count);
			float phi = float(i) * 2.3999632 + rotation;
			float r = sqrt(f);
			vec3 h = vec3(cos(phi) * r, sin(phi) * r, sqrt(max(1.0 - f, 0.0)));
			float scale = mix(0.15, 1.0, f * f);
			vec3 s = p + (t * h.x + b * h.y + n * h.z) * radius * scale;
			vec4 clip = PROJECTION_MATRIX * vec4(s, 1.0);
			vec2 suv = clip.xy / clip.w * 0.5 + 0.5;
			if (suv.x < 0.0 || suv.y < 0.0 || suv.x > 1.0 || suv.y > 1.0) {
				continue;
			}
			float sd = texture(depth_texture, suv).r;
			if (is_far(sd)) {
				continue;
			}
			float scene_z = view_position(suv, sd, INV_PROJECTION_MATRIX).z;
			// Fade out occluders far in front (a character in front of a wall).
			float range = smoothstep(0.0, 1.0, radius / max(abs(p.z - scene_z), 0.00001));
			occlusion += (scene_z >= s.z + bias ? 1.0 : 0.0) * range;
		}
		float ao = 1.0 - occlusion / float(count);
		ALBEDO = vec3(clamp(pow(ao, intensity), 0.0, 1.0));
	}
}
