extends Node

# Simple asset swap helper for models/textures.

func apply_texture(model_path: String, texture_path: String) -> bool:
    if not ResourceLoader.exists(model_path) or not ResourceLoader.exists(texture_path):
        push_error("Model or texture path not found: %s, %s" % [model_path, texture_path])
        return false

    var model = ResourceLoader.load(model_path)
    var tex = ResourceLoader.load(texture_path)
    if not model or not tex:
        push_error("Failed to load model or texture")
        return false

    # This is placeholder; actual 3D model type handling required.
    if model is MeshInstance3D and tex is Texture2D:
        model.set_surface_override_material(0, StandardMaterial3D.new())
        model.get_surface_override_material(0).albedo_texture = tex
        return true

    print("Asset replacement triggered. Implement type-specific material swap")
    return true
