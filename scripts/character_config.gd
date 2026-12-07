extends RefCounted
class_name GK3CharacterConfig

# CHARACTERS.TXT (gengine CharacterManager): one [XXX] section per 3-letter
# character code with the mesh/group/point indices of the hip and shoe "axes"
# points, head mesh, walker height, shoe thickness and walk animations.
# Returns { "GAB": { hip_mesh, hip_group, hip_point, lshoe_*, rshoe_*,
# head_mesh, head_fov / head_comfortable_fov (Vector4 l,t,r,b degrees or null),
# model_name, mouth_name (face id), walker_height, shoe_thickness, start_anim, walk_anim, stop_anim,
# clothes: [[timeblock, anim], ...] }, ... }.

const KEYS := {
	"hipaxesmeshindex": "hip_mesh", "hipaxesgroupindex": "hip_group", "hipaxespointindex": "hip_point",
	"lshoeaxesmeshindex": "lshoe_mesh", "lshoeaxesgroupindex": "lshoe_group", "lshoeaxespointindex": "lshoe_point",
	"rshoeaxesmeshindex": "rshoe_mesh", "rshoeaxesgroupindex": "rshoe_group", "rshoeaxespointindex": "rshoe_point",
	"headmeshindex": "head_mesh",
}

static func parse(text: String) -> Dictionary:
	var configs := {}
	var current := {}
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("["):
			var code := line.substr(1, line.find("]") - 1).strip_edges().to_upper()
			current = { "code": code, "clothes": [] }
			configs[code] = current
			continue
		if current.is_empty():
			continue
		var eq := line.find("=")
		if eq < 0:
			continue
		var key := line.substr(0, eq).strip_edges()
		var value := line.substr(eq + 1).strip_edges()
		var lower := key.to_lower()
		if KEYS.has(lower):
			current[KEYS[lower]] = value.to_int()
		elif lower == "walkerheight":
			current.walker_height = value.to_float()
		elif lower == "shoethickness":
			current.shoe_thickness = value.to_float()
		elif lower == "startanim":
			current.start_anim = value
		elif lower == "contanim":
			current.walk_anim = value
		elif lower == "stopanim":
			current.stop_anim = value
		elif lower == "startturnleftanim":
			current.turn_left_anim = value
		elif lower == "startturnrightanim":
			current.turn_right_anim = value
		elif lower == "headfov":
			current.head_fov = GK3HeadTurn.parse_rect(value)
		elif lower == "headcomfortablefov":
			current.head_comfortable_fov = GK3HeadTurn.parse_rect(value)
		elif lower == "modelname":
			current.model_name = value
		elif lower == "mouthname":
			# FACES.TXT section / <face>_FACE texture (gengine CharacterManager
			# faceIdentifier; LH2 uses LHO). Default: the section's own code.
			current.mouth_name = value
		elif lower.begins_with("clothes"):
			current.clothes.append([key.substr(7).strip_edges(), value])
	return configs

# True when the hip/shoe indices needed for floor/facing are present.
static func has_axes(config: Dictionary) -> bool:
	for key in ["hip_mesh", "hip_group", "hip_point", "lshoe_mesh", "lshoe_group", "lshoe_point", "rshoe_mesh", "rshoe_group", "rshoe_point"]:
		if not config.has(key):
			return false
	return true
