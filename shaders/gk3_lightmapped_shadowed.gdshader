// GK3 BSP surface shading with real-time character shadows (experimental
// option). Same lightmapped look as gk3_lightmapped.gdshader, but lit so it
// can receive shadows from the one "CharacterShadowLight" directional light.
// The light's own color/energy is ignored. Its shadow attenuation only darkens
// the lightmapped texel (shadow_strength), so unshadowed surfaces look
// identical to the unlit shader. Ambient light is disabled, and other lights
// are kept off this surface's visual layer.
shader_type spatial;
render_mode cull_disabled, ambient_light_disabled, specular_disabled;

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
	ALBEDO = clamp(base.rgb * light * brightness, 0.0, 1.0);
}

void light() {
	// Lit result = ALBEDO * DIFFUSE_LIGHT: 1 where the light reaches, darker in shadow.
	DIFFUSE_LIGHT += vec3(mix(1.0 - shadow_strength, 1.0, ATTENUATION));
}
