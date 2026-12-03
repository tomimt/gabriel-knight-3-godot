class_name GK3SoundtrackPlayer
extends RefCounted

# GK3SoundtrackPlayer: .STK soundtracks, the node lists that build the scene
# music and ambience out of short sounds. Evidence:
#
# Parsing (GK3.exe; analysis doc "Soundtracks"):
#   FUN_0051bf91  section loop: "SOUND" -> FUN_0051c033 (a sound node),
#                 "PRS" -> FUN_0051c063, "WAIT" -> FUN_0051c0e0, then the
#                 [SoundTrack] SoundType key (FUN_0051c110).
#   FUN_0051b52b  sound keys: Name (empty = no node), Volume (float), Repeat,
#                 Random, Loop, StopMethod, FadeInMS, FadeOutMS, 3D and, only
#                 with 3D, MinDist, MaxDist (default MinDist + 1; below MinDist
#                 -> MinDist * 3), X, Y, Z, Follow. Defaults from the ctor
#                 FUN_0051b0eb: volume 100, random 100, MinDist 60, MaxDist 840.
#                 StopMethod 1 = fade out, 2 = immediate, anything else = play
#                 to end, except that Loop turns play-to-end into immediate.
#   FUN_0051ba55  wait keys: MinWaitMS, MaxWaitMS, Repeat, Random (ctor
#                 FUN_0051ba0e: 0, 0, 0, 100).
#   FUN_0051c063  a PRS sound gets Repeat 0 and joins the last node if that is a
#                 PRS group (node type 3), else starts a new group.
#   FUN_0051b2ef  stopping a playing sound: fade out (method 1 with FadeOutMS > 0),
#                 stop at once (method 1 without a fade, or method 2), or let it
#                 play to its end (method 0).
#
# Playback: the exe's node update is not decompilable (its vtable slots
# 0x51c432/0x51c541/0x51c572 have no Ghidra procedures), so it follows gengine
# SoundtrackPlayer / Soundtrack.cpp: nodes run in order and wrap; each node
# counts its executions; a node at its Repeat limit is skipped; a failed Random
# roll (1..100 > Random) still counts; a wait node waits min..max ms; a sound
# node waits for the sound's length; a looping sound node holds the list; a
# non-looping soundtrack (ANM PLAYSOUNDTRACKTBS) ends after one pass; a
# soundtrack whose nodes have all hit their limits stops.

enum StopMethod { PLAY_TO_END, FADE_OUT, IMMEDIATE }

# Hooks set by the owner.
# (node: Dictionary, sound_type: String, from_seconds: float) -> { handle, duration } or {}
var start_sound := Callable()
# (handle: Variant, fade_seconds: float) -> void; fade 0 = stop now
var stop_sound := Callable()
# (handle: Variant, follow: String) -> void; keeps a Follow sound on its model
var update_sound := Callable()

var rng := RandomNumberGenerator.new()

var _playing: Array[Playing] = []


class Playing:
	var name := ""
	var soundtrack := {}
	var non_looping := false
	var counts: Array[int] = []
	var index := -1
	var timer := 0.0
	var duration := 0.0
	var handle: Variant = null
	var sound := {}            # the sound node now playing (for PRS, the pick)
	var sound_pick := -1       # PRS pick index
	var stop_method := StopMethod.IMMEDIATE
	var fade_out_ms := 0

	func nodes() -> Array:
		return soundtrack.get("nodes", [])


# ---- Parsing ----

# Parses .STK text into { sound_type, nodes }. Nodes are dictionaries with
# kind "sound" / "wait" / "prs".
static func parse(text: String) -> Dictionary:
	var nodes: Array = []
	var sound_type := ""
	var section := ""
	var keys := {}
	var sections: Array = []
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line == "" or line.begins_with(";"):
			continue
		if line.begins_with("["):
			if section != "":
				sections.append([section, keys])
			var end := line.find("]")
			section = (line.substr(1, end - 1) if end > 0 else line.substr(1)).strip_edges().to_upper()
			keys = {}
			continue
		var eq := line.find("=")
		if eq < 0 or section == "":
			continue
		keys[line.substr(0, eq).strip_edges().to_lower()] = line.substr(eq + 1).strip_edges()
	if section != "":
		sections.append([section, keys])
	for entry: Array in sections:
		var values: Dictionary = entry[1]
		match str(entry[0]):
			"SOUND":
				var sound := _parse_sound(values)
				if not sound.is_empty():
					nodes.append(sound)
			"PRS":
				var pick := _parse_sound(values)
				if pick.is_empty():
					continue
				pick.repeat = 0
				if nodes.is_empty() or str((nodes.back() as Dictionary).kind) != "prs":
					nodes.append({ "kind": "prs", "sounds": [], "repeat": 0, "random": 100 })
				((nodes.back() as Dictionary).sounds as Array).append(pick)
			"WAIT":
				nodes.append({
					"kind": "wait",
					"min_ms": _int(values, "minwaitms", 0),
					"max_ms": _int(values, "maxwaitms", 0),
					"repeat": _int(values, "repeat", 0),
					"random": _int(values, "random", 100),
				})
			"SOUNDTRACK":
				sound_type = str(values.get("soundtype", sound_type))
	return { "sound_type": sound_type, "nodes": nodes }

static func _parse_sound(values: Dictionary) -> Dictionary:
	var sound_name := str(values.get("name", ""))
	if sound_name == "":
		return {}
	var loop := _int(values, "loop", 0) != 0
	var method := _int(values, "stopmethod", 0)
	var stop_method := StopMethod.PLAY_TO_END
	if method == 1:
		stop_method = StopMethod.FADE_OUT
	elif method == 2 or loop:
		stop_method = StopMethod.IMMEDIATE
	var node := {
		"kind": "sound",
		"name": sound_name,
		"volume": _float(values, "volume", 100.0),
		"repeat": _int(values, "repeat", 0),
		"random": _int(values, "random", 100),
		"loop": loop,
		"stop_method": stop_method,
		"fade_in_ms": _int(values, "fadeinms", 0),
		"fade_out_ms": _int(values, "fadeoutms", 0),
		"is_3d": _int(values, "3d", 0) != 0,
		"min_dist": 60.0,
		"max_dist": 840.0,
		"position": Vector3.ZERO,
		"follow": "",
	}
	if node.is_3d:
		var min_dist := _float(values, "mindist", 60.0)
		var max_dist := _float(values, "maxdist", min_dist + 1.0)
		if max_dist < min_dist:
			max_dist = min_dist * 3.0
		node.min_dist = min_dist
		node.max_dist = max_dist
		node.position = Vector3(_float(values, "x", 0.0), _float(values, "y", 0.0), _float(values, "z", 0.0))
		node.follow = str(values.get("follow", ""))
	return node

static func _int(values: Dictionary, key: String, default: int) -> int:
	return str(values[key]).to_int() if values.has(key) else default

static func _float(values: Dictionary, key: String, default: float) -> float:
	return str(values[key]).to_float() if values.has(key) else default


# ---- Playback ----

func is_playing(soundtrack_name: String) -> bool:
	return _find(soundtrack_name) >= 0

func playing_names() -> PackedStringArray:
	var names := PackedStringArray()
	for p in _playing:
		names.append(p.name)
	return names

# Starts a parsed soundtrack; a soundtrack already playing is left alone.
func play(soundtrack_name: String, soundtrack: Dictionary, non_looping := false) -> void:
	if is_playing(soundtrack_name):
		return
	var p := Playing.new()
	p.name = soundtrack_name.get_basename().to_upper()
	p.soundtrack = soundtrack
	p.non_looping = non_looping
	p.counts.resize(p.nodes().size())
	_playing.append(p)
	_next_node(p)

# Stops a soundtrack; how its current sound ends depends on the node's stop
# method. force also cuts play-to-end sounds (scene unload).
func stop(soundtrack_name: String, force := false) -> void:
	var i := _find(soundtrack_name)
	if i >= 0:
		_stop_sound(_playing[i], force)
		_playing.remove_at(i)

func stop_all(force := false) -> void:
	for p in _playing:
		_stop_sound(p, force)
	_playing.clear()

func advance(delta: float) -> void:
	for p: Playing in _playing.duplicate():
		if p.handle != null and str(p.sound.get("follow", "")) != "" and update_sound.is_valid():
			update_sound.call(p.handle, str(p.sound.follow))
		# A looping sound node holds the list (the audio itself loops), even when
		# its Random roll failed: then the soundtrack stays silent (gengine
		# SoundNode::IsLooping; LBYSNDTRKL2.STK's lone Loop=1 Random=32 node).
		var nodes := p.nodes()
		if p.index >= 0 and p.index < nodes.size() and bool((nodes[p.index] as Dictionary).get("loop", false)) 				and str((nodes[p.index] as Dictionary).kind) == "sound":
			continue
		if p.timer >= 0.0:
			p.timer -= delta
			if p.timer <= 0.0:
				_next_node(p)
	for i in range(_playing.size() - 1, -1, -1):
		if _all_nodes_done(_playing[i]):
			_stop_sound(_playing[i], false)
			_playing.remove_at(i)

func _find(soundtrack_name: String) -> int:
	var key := soundtrack_name.get_basename().to_upper()
	for i in _playing.size():
		if _playing[i].name == key:
			return i
	return -1

func _all_nodes_done(p: Playing) -> bool:
	var nodes := p.nodes()
	for i in nodes.size():
		if p.non_looping:
			if p.counts[i] == 0:
				return false
		else:
			var repeat := int((nodes[i] as Dictionary).get("repeat", 0))
			if repeat == 0 or repeat - p.counts[i] > 0:
				return false
	return true

func _next_node(p: Playing) -> void:
	var nodes := p.nodes()
	if nodes.is_empty():
		p.timer = 0.0
		return
	if p.index >= 0 and p.index < nodes.size():
		p.counts[p.index] += 1
	p.index += 1
	if p.non_looping and p.index >= nodes.size():
		p.timer = 0.0
		return
	p.index %= nodes.size()
	var node: Dictionary = nodes[p.index]
	var repeat := int(node.get("repeat", 0))
	if repeat > 0 and repeat - p.counts[p.index] <= 0:
		p.timer = 0.0
		return
	p.timer = _execute(p, node) / 1000.0

# Runs a node; returns how long to stay on it (ms).
func _execute(p: Playing, node: Dictionary) -> float:
	match str(node.kind):
		"wait":
			p.handle = null
			p.sound = {}
			p.stop_method = StopMethod.IMMEDIATE
			if rng.randi_range(1, 100) > int(node.random):
				return 0.0
			var min_ms := int(node.min_ms)
			var max_ms := int(node.max_ms)
			if min_ms == max_ms or (max_ms == 0 and min_ms > 0) or (max_ms != 0 and min_ms > max_ms):
				return float(min_ms)
			return float(rng.randi_range(min_ms, max_ms))
		"prs":
			var sounds: Array = node.get("sounds", [])
			if sounds.is_empty():
				return 0.0
			var pick := rng.randi_range(0, sounds.size() - 1)
			var ms := _play_sound(p, sounds[pick], 0.0)
			p.sound_pick = pick
			return ms
		_:
			p.sound_pick = -1
			return _play_sound(p, node, 0.0)

func _play_sound(p: Playing, sound: Dictionary, from_seconds: float) -> float:
	p.handle = null
	p.sound = {}
	p.duration = 0.0
	if from_seconds <= 0.0 and rng.randi_range(1, 100) > int(sound.random):
		return 0.0
	if not start_sound.is_valid():
		return 0.0
	var started: Dictionary = start_sound.call(sound, str(p.soundtrack.get("sound_type", "")), from_seconds)
	if started.is_empty():
		return 0.0
	p.handle = started.get("handle")
	p.sound = sound
	p.duration = float(started.get("duration", 0.0))
	p.stop_method = int(sound.stop_method)
	p.fade_out_ms = int(sound.fade_out_ms)
	return maxf(p.duration - from_seconds, 0.0) * 1000.0

func _stop_sound(p: Playing, force: bool) -> void:
	if p.handle == null or not stop_sound.is_valid():
		return
	match p.stop_method:
		StopMethod.FADE_OUT:
			stop_sound.call(p.handle, p.fade_out_ms / 1000.0)
		StopMethod.IMMEDIATE:
			stop_sound.call(p.handle, 0.0)
		_:
			if force:
				stop_sound.call(p.handle, 0.0)
	p.handle = null


# ---- Save / load ----
# The exe saves each soundtrack's position ([Restore] State, MS, CurrentNode,
# CurrentSound, CurrentSoundHandle; FUN_0051c235 / FUN_0051c110), so a loaded
# game resumes the current node, and a sound resumes where it was.

func get_state() -> Array:
	var out := []
	for p in _playing:
		out.append({
			"name": p.name, "non_looping": p.non_looping, "index": p.index,
			"counts": p.counts.duplicate(), "timer": p.timer,
			"sounding": p.handle != null, "pick": p.sound_pick,
			"elapsed": maxf(p.duration - p.timer, 0.0) if not bool(p.sound.get("loop", false)) else 0.0,
		})
	return out

# soundtracks: name -> parsed soundtrack.
func set_state(state: Array, soundtracks: Dictionary) -> void:
	stop_all(true)
	for entry: Dictionary in state:
		var key := str(entry.get("name", "")).to_upper()
		if not soundtracks.has(key):
			continue
		var p := Playing.new()
		p.name = key
		p.soundtrack = soundtracks[key]
		p.non_looping = bool(entry.get("non_looping", false))
		var nodes := p.nodes()
		p.counts.resize(nodes.size())
		var counts: Array = entry.get("counts", [])
		for i in mini(counts.size(), nodes.size()):
			p.counts[i] = int(counts[i])
		p.index = int(entry.get("index", -1))
		p.timer = float(entry.get("timer", 0.0))
		_playing.append(p)
		if p.index < 0 or p.index >= nodes.size() or not bool(entry.get("sounding", false)):
			continue
		var node: Dictionary = nodes[p.index]
		var sound := node
		if str(node.kind) == "prs":
			var sounds: Array = node.get("sounds", [])
			var pick := int(entry.get("pick", -1))
			if pick < 0 or pick >= sounds.size():
				continue
			sound = sounds[pick]
			p.sound_pick = pick
		elif str(node.kind) != "sound":
			continue
		var ms := _play_sound(p, sound, maxf(float(entry.get("elapsed", 0.0)), 0.001))
		if not bool(sound.get("loop", false)):
			p.timer = ms / 1000.0
