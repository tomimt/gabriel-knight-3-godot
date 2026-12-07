extends RefCounted
class_name GK3Animation

# GK3Animation — a .ANM animation (gengine Animation::ParseFromData): INI-like
# sections whose first line is a count, then "frame, ..." rows. Each row becomes
# a node that fires on that frame:
#   [HEADER]       frame count
#   [ACTIONS]      frame, act[, 8 numbers]   vertex anim (".ACT" named <model>_<anim>);
#                  with the numbers it is absolute: placed at
#                  worldToModel + rotY(worldToModelHeading) * modelToActor,
#                  heading worldToModelHeading - modelToActorHeading
#   [SVISIBILITY]  frame, scene, model, visible     BSP object visibility
#   [MVISIBILITY]  frame, model, [mesh, submesh,] visible
#   [STEXTURES]    frame, scene, model, texture     (parsed, not applied yet)
#   [MTEXTURES]    frame, model, mesh, submesh, texture
#   [SOUNDS]       frame, sound, volume, ...        (parsed, no audio yet)
#   [OPTIONS]      FRAMERATE n (default 15)
#   [GK3]          frame, KEYWORD, ...  CAMERA name [GLIDE]; dialogue keywords
#                  (SPEAKER, CAPTION, SPEAKERCAPTION, DIALOGUECUE, DIALOGUE, LIPSYNCH,
#                  FACETEX, ...) and FOOTSTEP etc. are reported as gk3 events

const NODE_VERTEX := "vertex"
const NODE_SCENE_VISIBILITY := "scene_visibility"
const NODE_MODEL_VISIBILITY := "model_visibility"
const NODE_SCENE_TEXTURE := "scene_texture"
const NODE_MODEL_TEXTURE := "model_texture"
const NODE_SOUND := "sound"
const NODE_CAMERA := "camera"
const NODE_GK3 := "gk3"

var name := ""
var frame_count := 0
var frames_per_second := 15
var frames := {}           # frame -> Array of node dictionaries
var vertex_nodes := []     # every vertex node (for Stop)


static func parse(text: String, asset_name := "") -> GK3Animation:
	var anim := GK3Animation.new()
	anim.name = asset_name
	var section := ""
	var first_line := true
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("["):
			section = line.substr(1, line.find("]") - 1).strip_edges().to_upper()
			first_line = true
			continue
		var entries := line.split(",")
		for i in entries.size():
			entries[i] = entries[i].strip_edges()
		if section == "HEADER":
			if first_line:
				anim.frame_count = atoi(entries[0])
			first_line = false
			continue
		# Every other section starts with a count line (gengine skips lines[0]).
		if first_line:
			first_line = false
			continue
		anim._add_row(section, entries)
	anim._clamp_frames()
	return anim

func _add_row(section: String, e: PackedStringArray) -> void:
	if section == "OPTIONS":
		if e.size() >= 3 and e[1].to_upper() == "FRAMERATE":
			frames_per_second = maxi(1, atoi(e[2]))
		return
	if e.size() < 2:
		return
	var frame := atoi(e[0])
	var node := { "frame": frame }
	match section:
		"ACTIONS":
			node.type = NODE_VERTEX
			node.act = _key(e[1])
			node.absolute = false
			if e.size() >= 6:
				node.absolute = true
				node.model_to_actor_offset = Vector3(-e[2].to_float(), -e[4].to_float(), -e[3].to_float())
				node.model_to_actor_heading = e[5].to_float()
				node.world_to_model_offset = Vector3.ZERO
				node.world_to_model_heading = 0.0
				if e.size() >= 10:
					node.world_to_model_offset = Vector3(e[6].to_float(), e[8].to_float(), e[7].to_float())
					node.world_to_model_heading = e[9].to_float()
			# Walker DOR helpers run first (gengine inserts them at the front).
			var is_dor := str(node.act).to_upper().begins_with("DOR_")
			if is_dor:
				vertex_nodes.push_front(node)
			else:
				vertex_nodes.append(node)
			_add_node(frame, node, is_dor)
			return
		"SVISIBILITY":
			if e.size() < 4:
				return
			node.merge({ "type": NODE_SCENE_VISIBILITY, "scene": _key(e[1]), "model": _key(e[2]), "visible": parse_bool(e[3]) })
		"MVISIBILITY":
			node.merge({ "type": NODE_MODEL_VISIBILITY, "model": _key(e[1]), "mesh": -1, "submesh": -1 })
			if e.size() > 4:
				node.merge({ "mesh": atoi(e[2]), "submesh": atoi(e[3]), "visible": parse_bool(e[4]) }, true)  # overwrite the -1 defaults
			elif e.size() > 2:
				node.visible = parse_bool(e[2])
			else:
				return
		"STEXTURES":
			if e.size() < 4:
				return
			node.merge({ "type": NODE_SCENE_TEXTURE, "scene": _key(e[1]), "model": _key(e[2]), "texture": _key(e[3]) })
		"MTEXTURES":
			if e.size() < 5:
				return
			node.merge({ "type": NODE_MODEL_TEXTURE, "model": _key(e[1]), "mesh": atoi(e[2]), "submesh": atoi(e[3]), "texture": _key(e[4]) })
		"SOUNDS":
			node.merge({ "type": NODE_SOUND, "sound": _key(e[1]), "volume": atoi(e[2]) if e.size() > 2 else 100, "args": e.slice(3) })
		"GK3":
			var keyword := _key(e[1]).to_upper()
			if keyword == "CAMERA" and e.size() >= 3:
				var glide := false
				for i in range(3, e.size()):
					glide = glide or _key(e[i]).to_upper() == "GLIDE"
				node.merge({ "type": NODE_CAMERA, "camera": _key(e[2]), "glide": glide })
			else:
				node.merge({ "type": NODE_GK3, "keyword": keyword, "args": e.slice(2) })
				# SPEAKER runs before the frame's other nodes (gengine inserts it first).
				if keyword == "SPEAKER":
					_add_node(frame, node, true)
					return
		_:
			return
	_add_node(frame, node, false)

func _add_node(frame: int, node: Dictionary, front: bool) -> void:
	if not frames.has(frame):
		frames[frame] = []
	if front:
		frames[frame].push_front(node)
	else:
		frames[frame].append(node)

# C atoi, as GK3/gengine read ANM numbers (gengine StringUtil::ToInt): leading
# sign and digits only. String.to_int() skips non-digits instead, so the
# shipped typo "14\6,DIALOGUECUE" (E0NK1239293.YAK, ARM202P ChatMosely) read
# as frame 146 of 17, the cue never fired and the scene hung.
static func atoi(text: String) -> int:
	var t := text.strip_edges()
	var i := 0
	if i < t.length() and (t[i] == "-" or t[i] == "+"):
		i += 1
	while i < t.length() and t[i] >= "0" and t[i] <= "9":
		i += 1
	return t.substr(0, i).to_int()

# gengine Animation::ParseFromData: nodes on a frame past the end ("rare data
# entry errors") are clamped to the last frame. 28 shipped YAKs put their
# DIALOGUECUE past the last frame (E0V7CT44QS1: frame 450 of 51); unclamped,
# the cue never fires and the dialogue never ends.
func _clamp_frames() -> void:
	var last := maxi(frame_count - 1, 0)
	var late := frames.keys().filter(func(f: int) -> bool: return f > last)
	late.sort()
	for f: int in late:
		for node: Dictionary in frames[f]:
			node.frame = last
			_add_node(last, node, false)
		frames.erase(f)

# INI entries can be "key=value"; gengine uses the key part for names.
static func _key(entry: String) -> String:
	var eq := entry.find("=")
	return (entry.substr(0, eq) if eq >= 0 else entry).strip_edges()

static func parse_bool(value: String) -> bool:
	var v := value.strip_edges().to_lower()
	return v == "1" or v == "true" or v == "yes" or v == "on" or v == "y" or v == "t"

func get_frame(frame: int) -> Array:
	return frames.get(frame, [])

func get_frame_duration() -> float:
	return 1.0 / float(frames_per_second)

# Absolute vertex node -> world transform of the model (gengine
# VertexAnimNode::CalcAbsolutePosition and the heading next to it).
static func absolute_transform(node: Dictionary) -> Transform3D:
	var world_to_model_heading: float = node.get("world_to_model_heading", 0.0)
	var rotation := Basis(Vector3.UP, deg_to_rad(world_to_model_heading))
	var position: Vector3 = node.get("world_to_model_offset", Vector3.ZERO) + rotation * (node.get("model_to_actor_offset", Vector3.ZERO) as Vector3)
	var heading := world_to_model_heading - float(node.get("model_to_actor_heading", 0.0))
	return Transform3D(Basis(Vector3.UP, deg_to_rad(heading)), position)

# The vertex node that plays on `model_name` at `frame` (or first at all), for
# Anim approaches (gengine GetVertexAnimationOnFrameForModel / GetFirst...).
func first_vertex_node_for_model(model_name: String, act_model_of: Callable) -> Dictionary:
	for node: Dictionary in vertex_nodes:
		if str(act_model_of.call(node.act)).nocasecmp_to(model_name) == 0:
			return node
	return {}
