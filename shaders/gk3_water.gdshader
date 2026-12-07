// Experimental "modern water" (Options; GameSettings.modern_water). Not in the
// original: GK3 draws water as plain (sometimes texture-swapped) textures.
//
// Drawn as the next pass of a water surface's own material, over the same
// geometry. It re-samples the original texture with two drifting, rippled UV
// layers (so the water keeps its painted colours), keeps the surface's lighting
// (BSP: the baked lightmap, x2 as gk3_lightmapped; models: scene lights) and
// adds a fresnel sky reflection and sun glints from a procedural ripple normal.
// mode 0 = still/flowing surface, 1 = falling water (scrolls down the texture).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D albedo_texture : filter_linear_mipmap, repeat_enable;
uniform sampler2D lightmap_texture : filter_linear, repeat_disable;
uniform bool baked_lighting = false;   // true on BSP surfaces (lightmap in UV2)
uniform float lightmap_multiplier = 2.0;
uniform float brightness = 1.0;
uniform vec3 tint = vec3(1.0);         // the model material's albedo_color
uniform int mode = 0;
uniform float alpha_scissor = 0.1;
uniform float ripple_scale = 7.0;      // ripples per texture repeat
uniform float ripple_strength = 0.35;
uniform float flow_speed = 1.0;
uniform vec3 sky_color : source_color = vec3(0.62, 0.70, 0.78);
uniform vec3 sun_direction = vec3(0.35, 0.85, 0.25);   // world space, towards the sun
uniform float reflection = 0.32;
uniform float glint = 0.7;
// BSP object visibility, as gk3_lightmapped (hidden objects stay hidden).
uniform sampler2D object_hidden_mask : filter_nearest, repeat_disable;
uniform bool use_object_mask = false;
varying flat int object_id;
varying vec3 world_pos;
varying vec3 world_normal;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

// Two octaves of drifting noise: the ripple height field.
float ripples(vec2 p, float t) {
	return noise(p + vec2(t * 0.35, t * 0.22)) * 0.65
		+ noise(p * 2.1 - vec2(t * 0.28, -t * 0.4)) * 0.35;
}

void vertex() {
	object_id = int(round(COLOR.r * 255.0)) + int(round(COLOR.g * 255.0)) * 256;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	if (use_object_mask) {
		ivec2 mask_size = textureSize(object_hidden_mask, 0);
		ivec2 texel = ivec2(object_id % mask_size.x, object_id / mask_size.x);
		if (texelFetch(object_hidden_mask, texel, 0).r > 0.5) {
			discard;
		}
	}
	float t = TIME * flow_speed;
	vec2 p = UV * ripple_scale;
	float h = ripples(p, t);
	float e = 0.05;
	vec2 grad = vec2(ripples(p + vec2(e, 0.0), t) - h, ripples(p + vec2(0.0, e), t) - h) / e;
	vec2 wobble = grad * 0.004;

	vec4 base;
	float alpha;
	if (mode == 1) {
		// Falling water: the streaks run down the texture, wavering a little.
		vec2 uv = UV + vec2(wobble.x, -t * 0.45);
		base = texture(albedo_texture, uv);
		alpha = base.a;
	} else {
		vec2 uv1 = UV + wobble + vec2(t * 0.012, t * 0.007);
		vec2 uv2 = UV * 1.37 - wobble + vec2(-t * 0.009, t * 0.013);
		base = mix(texture(albedo_texture, uv1), texture(albedo_texture, uv2), 0.35);
		// The outline stays where the original texture puts it.
		alpha = texture(albedo_texture, UV).a;
	}
	if (alpha < alpha_scissor) {
		discard;
	}

	// Ripple normal in world space (the surface normal tilted by the height
	// gradient), for the reflection and glints.
	vec3 n = world_normal;
	if (!FRONT_FACING) {
		n = -n;
	}
	vec3 helper = abs(n.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	vec3 tangent = normalize(cross(helper, n));
	vec3 bitangent = cross(n, tangent);
	vec3 rn = normalize(n - (tangent * grad.x + bitangent * grad.y) * ripple_strength * 0.25);
	vec3 to_eye = normalize(CAMERA_POSITION_WORLD - world_pos);
	float fresnel = pow(1.0 - clamp(dot(rn, to_eye), 0.0, 1.0), 4.0);
	float sparkle = pow(max(dot(reflect(-to_eye, rn), normalize(sun_direction)), 0.0), 90.0);

	vec3 light = vec3(1.0);
	if (baked_lighting) {
		light = texture(lightmap_texture, UV2).rgb * lightmap_multiplier;
	}
	float light_level = clamp(dot(light, vec3(0.333)), 0.0, 1.0);
	vec3 water = base.rgb * tint;
	if (baked_lighting) {
		water = water * light * brightness;
	}
	water = mix(water, sky_color * max(light_level, 0.35), fresnel * reflection);
	vec3 glints = vec3(sparkle * glint * light_level);
	if (mode == 1) {
		glints *= 0.4;
	}

	if (baked_lighting) {
		// BSP surfaces are outside the scene lights (LAYER_BSP), as unshaded.
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		ROUGHNESS = 1.0;
		EMISSION = clamp(water + glints, 0.0, 1.0);
	} else {
		ALBEDO = water;
		ROUGHNESS = 0.12;
		SPECULAR = 0.6;
		NORMAL = normalize((VIEW_MATRIX * vec4(rn, 0.0)).xyz);
		EMISSION = glints;
	}
	ALPHA = 1.0;
}
