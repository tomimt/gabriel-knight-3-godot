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
// BSP object visibility: one texel per object id (id = COLOR.r*255 + COLOR.g*255*256),
// red > 0.5 = hidden. Hidden SIF models, hit tests and Sheep HideModel use this.
uniform sampler2D object_hidden_mask : filter_nearest, repeat_disable;
uniform bool use_object_mask = false;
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
	// GK3 alpha-test transparency (magenta texels decode to alpha 0).
	if (base.a < alpha_scissor) {
		discard;
	}
	vec3 light = texture(lightmap_texture, UV2).rgb * lightmap_multiplier;
	ALBEDO = clamp(base.rgb * light * brightness, 0.0, 1.0);
}
