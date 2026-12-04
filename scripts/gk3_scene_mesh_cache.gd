extends Resource
class_name GK3SceneMeshCache

# Cached, pre-built representation of a decoded GK3 .BSP scene, saved to
# user://gk3_cache/meshes so repeat launches skip the GDScript BSP parser.
@export var mesh: ArrayMesh
@export var surface_texture_names: PackedStringArray = PackedStringArray()
# Per mesh surface: drawn translucent (BSP kShadowTextureFlag, multiply blend).
@export var surface_translucent: PackedByteArray = PackedByteArray()
@export var light_positions: PackedVector3Array = PackedVector3Array()
@export var light_radii: PackedFloat32Array = PackedFloat32Array()
@export var light_surfaces: PackedInt32Array = PackedInt32Array()
@export var polygon_count: int = 0
@export var vertex_count: int = 0
@export var triangle_count: int = 0
# Scene lightmaps packed into one atlas; the mesh's UV2 indexes into it. Null if
# the scene has no .MUL lightmap file.
@export var lightmap_atlas: Image
# BSP object names, indexed by the object id stored in vertex COLOR (r + g*256).
@export var object_names: PackedStringArray = PackedStringArray()
