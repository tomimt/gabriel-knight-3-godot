shader_type sky;

// GK3 scene skybox (SCN [SKYBOX]). Follows gengine Skybox: a cubemap sampled by
// view direction, so it stays fixed in the world while the camera turns and is
// always infinitely far away. Faces use OpenGL cubemap order (gengine
// GAPI_OpenGL::CreateCubemap): +X right, -X left, +Y up, -Y down, and the SCN's
// "back" texture at +Z, its "front" at -Z (SceneAsset::FixGK3SkyboxTextures).
// Up/down arrive already rotated counter-clockwise; the script fills missing
// faces with another face, as gengine does.
uniform sampler2D pos_x : source_color, filter_linear, repeat_disable;
uniform sampler2D neg_x : source_color, filter_linear, repeat_disable;
uniform sampler2D pos_y : source_color, filter_linear, repeat_disable;
uniform sampler2D neg_y : source_color, filter_linear, repeat_disable;
uniform sampler2D pos_z : source_color, filter_linear, repeat_disable;
uniform sampler2D neg_z : source_color, filter_linear, repeat_disable;
// SCN azimuth in radians (gengine Skybox::SetAzimuth -> Matrix4::MakeRotateY).
uniform float azimuth = 0.0;
// -1 when the scene geometry is mirrored on X (interpreter FLIP_SCENE_GEOMETRY_X).
uniform float flip_x = -1.0;

void sky() {
	// Godot world direction -> GK3 world direction.
	vec3 w = vec3(EYEDIR.x * flip_x, EYEDIR.y, EYEDIR.z);
	// Undo the skybox rotation (the cube mesh is drawn rotated by MakeRotateY).
	float c = cos(azimuth);
	float s = sin(azimuth);
	vec3 d = vec3(c * w.x - s * w.z, w.y, s * w.x + c * w.z);
	vec3 a = abs(d);
	vec2 uv;
	vec3 color;
	// OpenGL cubemap face selection (sc, tc, ma); v = 0 is the image's top row.
	if (a.x >= a.y && a.x >= a.z) {
		if (d.x > 0.0) {
			uv = vec2(-d.z, -d.y) / a.x;
			color = texture(pos_x, uv * 0.5 + 0.5).rgb;
		} else {
			uv = vec2(d.z, -d.y) / a.x;
			color = texture(neg_x, uv * 0.5 + 0.5).rgb;
		}
	} else if (a.y >= a.z) {
		if (d.y > 0.0) {
			uv = vec2(d.x, d.z) / a.y;
			color = texture(pos_y, uv * 0.5 + 0.5).rgb;
		} else {
			uv = vec2(d.x, -d.z) / a.y;
			color = texture(neg_y, uv * 0.5 + 0.5).rgb;
		}
	} else {
		if (d.z > 0.0) {
			uv = vec2(d.x, -d.y) / a.z;
			color = texture(pos_z, uv * 0.5 + 0.5).rgb;
		} else {
			uv = vec2(-d.x, -d.y) / a.z;
			color = texture(neg_z, uv * 0.5 + 0.5).rgb;
		}
	}
	COLOR = color;
}
