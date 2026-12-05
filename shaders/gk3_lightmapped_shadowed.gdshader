// GK3 BSP surface shading with real-time character shadows (experimental
// option). Same lightmapped look as gk3_lightmapped.gdshader, but lit so it
// can receive shadows from the "CharacterShadowLight" directional light (with
// "CharacterShadowMask" cancelling the BSP's own shadows; see light()).
// The lights' color/energy is ignored: the shadow attenuation only removes
// the shadow_strength share of the lightmapped texel, so unshadowed surfaces
// look identical to the unlit shader. Ambient light is disabled, and other lights
// are kept off this surface's visual layer.
shader_type spatial;
render_mode cull_back, ambient_light_disabled, specular_disabled;

uniform sampler2D albedo_texture : filter_linear_mipmap, repeat_enable;
uniform sampler2D lightmap_texture : filter_linear, repeat_disable;
uniform bool has_albedo_texture = true;
uniform vec4 fallback_color = vec4(0.7, 0.7, 0.7, 1.0);
uniform float lightmap_multiplier = 2.0;
uniform float brightness = 1.0;
uniform float alpha_scissor = 0.1;
uniform sampler2D object_hidden_mask : filter_nearest, repeat_disable;
uniform bool use_object_mask = false;
// How dark a character's shadow makes the surface (0 = no shadow, 1 = black).
uniform float shadow_strength = 0.6;
varying flat int object_id;
// The inverse of what one lit pass puts on screen for ALBEDO with
// DIFFUSE_LIGHT = 1. Measured with constant colours (LBY, one pass: ALBEDO
// 0.0625/0.125/0.25/0.5 -> 11/29/63/128 of 255): the identity with a toe at the
// dark end. A pass shows linear_to_srgb(srgb_to_linear(ALBEDO) * DIFFUSE) (light()
// sees the srgb_to_linear(ALBEDO) part as its ALBEDO), so
// DIFFUSE in 0..1 fades the colour to black and 1 leaves it as given.
vec3 lit_pass_input(vec3 y) {
	vec3 toe = 0.035 * pow(1.0 - clamp(2.0 * y, 0.0, 1.0), vec3(4.0)) * smoothstep(vec3(0.0), vec3(0.01), y);
	return y + toe;
}

vec3 srgb_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec3 linear_to_srgb(vec3 c) {
	return mix(1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, c * 12.92, step(c, vec3(0.0031308)));
}

// DIFFUSE_LIGHT that makes a pass show t * the fragment()'s ALBEDO (t in 0..1).
// The pass is not linear in DIFFUSE (see lit_pass_input): the light's t and the
// mask's 1 - t would otherwise add up to more than the colour wherever the
// shadow is partial (the hardware-filtered edges of every BSP shadow, acne):
// bright sawtooth lines along the room's own shadows.
// `albedo_linear` is light()'s ALBEDO, which Godot has already converted to
// linear (Compatibility scene.glsl: albedo = srgb_to_linear(albedo) before the
// lights). Treating it as sRGB linearised it twice, and for dark texels
// (the near-linear toe of the curve) the correction did nearly nothing.
vec3 pass_diffuse(vec3 albedo_linear, float t) {
	vec3 a_lin = max(albedo_linear, vec3(0.000001));
	return srgb_to_linear(linear_to_srgb(a_lin) * t) / a_lin;
}

void vertex() {
	object_id = int(round(COLOR.r * 255.0)) + int(round(COLOR.g * 255.0)) * 256;
}

void fragment() {
	if (use_object_mask) {
		ivec2 mask_size = textureSize(object_hidden_mask, 0);
		ivec2 texel = ivec2(object_id % mask_size.x, object_id / mask_size.x);
		if (texelFetch(object_hidden_mask, texel, 0).r > 0.5) {
			discard;
		}
	}
	vec4 base = has_albedo_texture ? texture(albedo_texture, UV) : fallback_color;
	if (base.a < alpha_scissor) {
		discard;
	}
	vec3 light = texture(lightmap_texture, UV2).rgb * lightmap_multiplier;
	vec3 color = clamp(base.rgb * light * brightness, 0.0, 1.0);
	// EMISSION reaches the screen unchanged, as the unshaded gk3_lightmapped's
	// ALBEDO does. Lit diffuse does not (see lit_pass_input; plain ALBEDO with
	// the old per-light DIFFUSE took the R25 average from 0.27 to 0.47), and
	// each shadowed light is an extra additive pass, so it can only add. So
	// emit the part a shadow keeps, and let light() add the rest back (through
	// lit_pass_input) where the light reaches: unshadowed texels match the
	// unlit shader.
	EMISSION = color * (1.0 - shadow_strength);
	ALBEDO = lit_pass_input(color * shadow_strength);
	// The side being looked at, from the geometry itself: the BSP's stored
	// normals point away from the visible side (floors measured pointing down),
	// so light() would test the wrong side with them.
	vec3 face = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	NORMAL = dot(face, -VERTEX) < 0.0 ? -face : face;
}

void light() {
	// 1 where the light reaches (EMISSION + this = the original colour), 0 in shadow.
	// Surfaces facing away from the light take no shadow: the BSP casts none, so
	// a shadow would otherwise reach them through the geometry in front (a
	// character's shadow on the far side of a wall, under a table, on a ceiling).
	// NORMAL is the visible side's face normal (set in fragment()).
	//
	// Two lights reach this surface with the same direction and shadow setup:
	// CharacterShadowLight (grey; BSP + characters cast) and CharacterShadowMask
	// (blue; only the BSP casts). Their sum, ATT_light + (1 - ATT_mask), is 1
	// except where only a character blocks the light (0): BSP-on-BSP shadows,
	// already in the lightmap, cancel, and the BSP occludes character shadows.
	// Each is its own additive pass. Any other light (the exterior SceneSun
	// reaches this pass despite its cull mask) adds nothing.
	// (A point light in interiors, directional outdoors; see interpreter
	// _apply_graphics_settings. Scene point lights are culled off this layer.)
	{
		float facing = smoothstep(0.0, 0.15, dot(NORMAL, LIGHT));
		float lit = mix(1.0, ATTENUATION, facing);
		vec3 c = LIGHT_COLOR;
		if (c.b > c.r * 2.0 + 0.000001) {
			DIFFUSE_LIGHT += pass_diffuse(ALBEDO, 1.0 - lit);
		} else if (c.r > 0.0 && abs(c.r - c.b) <= c.r * 0.02 && abs(c.r - c.g) <= c.r * 0.02) {
			DIFFUSE_LIGHT += pass_diffuse(ALBEDO, lit);
		}
	}
}
