// GK3 BSP surface shading with real-time character shadows (experimental
// option). Same lightmapped look as gk3_lightmapped.gdshader, but lit so it
// can receive shadows from the one "CharacterShadowLight" directional light.
// The light's own color/energy is ignored: its shadow attenuation only removes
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
// The inverse of what the lit pass puts on screen for ALBEDO * DIFFUSE_LIGHT
// = a (measured with constant colours, LBY: a 0.05/0.1/0.2/0.3/0.4 -> 0.06/
// 0.18/0.40/0.60/0.80; about 2a with a toe at the dark end).
vec3 lit_pass_input(vec3 y) {
	vec3 toe = 0.026 * pow(1.0 - clamp(y, 0.0, 1.0), vec3(4.0)) * smoothstep(vec3(0.0), vec3(0.02), y);
	return 0.5 * y + toe;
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
	// ALBEDO does. Lit diffuse does not: it comes out about doubled (that made
	// this shader twice as bright as the unlit one: R25 average 0.27 -> 0.47),
	// and the shadowed light is an extra additive pass, so it can only add. So
	// emit the part a shadow keeps, and let light() add the rest back (through
	// lit_pass_input) where the light reaches: unshadowed texels match the
	// unlit shader.
	EMISSION = color * (1.0 - shadow_strength);
	ALBEDO = lit_pass_input(color * shadow_strength);
}

void light() {
	// 1 where the light reaches (EMISSION + this = the original colour), 0 in shadow.
	if (LIGHT_IS_DIRECTIONAL) {
		DIFFUSE_LIGHT += vec3(ATTENUATION);
	}
}
