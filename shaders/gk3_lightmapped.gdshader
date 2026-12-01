// GK3 BSP surface shading: diffuse x (lightmap x 2), unlit.
// Matches gengine Uber.glsl FEATURE_LIGHTMAPS ("2x lighting", uLightmapMultiplier = 2)
// and the original's 1999 renderer, which multiplied 8-bit colors directly. The
// multiply therefore happens on raw (gamma-space) texel values (no source_color
// hints). The result is written as-is: measured in this project's Compatibility
// renderer, unshaded ALBEDO reaches the screen unchanged (0.214 in -> 54/255 out),
// so no linear conversion is wanted.
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D albedo_texture : filter_linear_mipmap, repeat_enable;
uniform sampler2D lightmap_texture : filter_linear, repeat_disable;
uniform bool has_albedo_texture = true;
uniform vec4 fallback_color = vec4(0.7, 0.7, 0.7, 1.0);
uniform float lightmap_multiplier = 2.0;
// Applied after the lightmap; 1.0 = original look.
uniform float brightness = 1.0;
uniform float alpha_scissor = 0.1;

void fragment() {
	vec4 base = has_albedo_texture ? texture(albedo_texture, UV) : fallback_color;
	// GK3 alpha-test transparency (magenta texels decode to alpha 0).
	if (base.a < alpha_scissor) {
		discard;
	}
	vec3 light = texture(lightmap_texture, UV2).rgb * lightmap_multiplier;
	ALBEDO = clamp(base.rgb * light * brightness, 0.0, 1.0);
}
