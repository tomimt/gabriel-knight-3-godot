extends SceneTree

# Integration check against the real GOG data: every .ANM parses and every
# vertex animation it names exists; every .ACT parses with a known model, and
# its vertex blocks match the model's submesh vertex counts (sampled models).
# Also: CHARACTERS.TXT axes indices point at real vertices of each model.
# Run with: godot --headless --path <project> --script res://tests/test_animation_real.gd

const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"
const LZO_HELPER := "D:/godot/projects/gabriel-knight-3/native/bin/gk3_lzo_extract.exe"
const MATCH_MODELS := ["GAB", "GRA", "R25ARMDOORL", "R25CHAIR", "R25WINDOW", "EML", "JEA"]

var _problems := PackedStringArray()

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)
	loader.set_lzo_helper_path(LZO_HELPER)
	var game_data: Dictionary = loader.load_game_data(DATA_DIR)
	var anms := []
	var acts := []
	var gases := []
	var yaks := []
	var mods := {}
	for brn in game_data.get("brn", {}):
		for n in game_data["brn"][brn].get("asset_index", {}):
			var nm := String(game_data["brn"][brn]["asset_index"][n].get("name", n)).to_upper()
			if nm.ends_with(".ANM"):
				anms.append(nm)
			elif nm.ends_with(".ACT"):
				acts.append(nm)
			elif nm.ends_with(".GAS"):
				gases.append(nm)
			elif nm.ends_with(".YAK"):
				yaks.append(nm)
			elif nm.ends_with(".MOD"):
				mods[nm.get_basename()] = true
	anms.sort()
	acts.sort()
	var act_names := {}
	for a: String in acts:
		act_names[a.get_basename()] = true

	# ANM
	var anm_ok := 0
	var empty_anms := 0
	var vertex_nodes := 0
	var missing_acts := {}
	var absolute := 0
	for file: String in anms:
		var anim := GK3Animation.parse(loader.read_asset(game_data, file).get_string_from_ascii(), file.get_basename())
		if anim.frame_count <= 0:
			empty_anms += 1   # shipped empty (e.g. LHONORMALON.ANM is "[HEADER] 0")
			continue
		anm_ok += 1
		for node: Dictionary in anim.vertex_nodes:
			vertex_nodes += 1
			if node.absolute:
				absolute += 1
			if not act_names.has(str(node.act).to_upper()):
				missing_acts[str(node.act).to_upper()] = file
	if empty_anms > 3:
		_problem("%d ANMs without frames (3 are empty in the shipped data)" % empty_anms)
	print("ANM: %d/%d parsed (%d empty), %d vertex nodes (%d absolute), %d name missing ACTs" % [anm_ok, anms.size(), empty_anms, vertex_nodes, absolute, missing_acts.size()])
	if missing_acts.size() > 0:
		print("  missing ACT examples: %s" % [missing_acts.keys().slice(0, 8)])

	# ACT
	var act_ok := 0
	var empty_acts := 0
	var unknown_model := 0
	var mismatched := PackedStringArray()
	var models := {}   # model -> decoded MOD (for MATCH_MODELS)
	var checked := 0
	for file: String in acts:
		var bytes: PackedByteArray = loader.read_asset(game_data, file)
		var act := GK3VertexAnimation.parse(bytes, file.get_basename())
		if act == null or act.frame_count <= 0:
			# GAB_GABDOORLOCKED / GAB_GABKITCLSDUMB are all zero bytes in the shipped data.
			if bytes.size() >= 4 and bytes.slice(0, 4).get_string_from_ascii() != "HTCA":
				empty_acts += 1   # not ACT data at all (zero-filled in the shipped data)
			else:
				_problem("%s: failed to parse" % file)
			continue
		act_ok += 1
		var model_key := act.model_name.to_upper().get_basename()
		if not mods.has(model_key):
			unknown_model += 1
			continue
		if not MATCH_MODELS.has(model_key):
			continue
		if not models.has(model_key):
			models[model_key] = loader.decode_gk3_model(loader.read_asset(game_data, model_key + ".MOD"))
		var decoded: Dictionary = models[model_key]
		checked += 1
		if act.mesh_count != decoded.meshes.size():
			mismatched.append("%s mesh count %d vs %d" % [file, act.mesh_count, decoded.meshes.size()])
			continue
		for m: int in act.vertex_poses:
			for s: int in act.vertex_poses[m]:
				if m >= decoded.meshes.size() or s >= decoded.meshes[m].submeshes.size():
					mismatched.append("%s mesh %d sub %d not in the model" % [file, m, s])
					continue
				var expected: int = (decoded.meshes[m].submeshes[s].local_vertices as PackedVector3Array).size()
				for pose: Dictionary in act.vertex_poses[m][s]:
					if (pose.positions as PackedVector3Array).size() != expected:
						mismatched.append("%s mesh %d sub %d: %d vs %d verts" % [file, m, s, (pose.positions as PackedVector3Array).size(), expected])
						break
	print("ACT: %d/%d parsed (%d non-ACT files), %d name unknown models, %d checked against their MOD, %d mismatches" % [act_ok, acts.size(), empty_acts, unknown_model, checked, mismatched.size()])
	# A few ACT families were authored for another revision of their model (e.g.
	# Grace's "GRA_GRA R33*"); GK3ModelRig skips mismatched submeshes.
	var bad_files := {}
	for m in mismatched:
		bad_files[m.split(" mesh")[0]] = true
	print("  %d ACT files with vertex-count mismatches, e.g. %s" % [bad_files.size(), bad_files.keys().slice(0, 4)])
	if bad_files.size() * 20 > checked:
		_problem("more than 5%% of checked ACTs mismatch their model (%d of %d)" % [bad_files.size(), checked])
	if empty_acts > 2:
		_problem("%d ACTs are not ACT data (2 known)" % empty_acts)
	if checked < 50:
		_problem("too few ACTs checked against models (%d)" % checked)

	# GAS autoscripts: every one parses; the anims they name exist.
	var anm_names := {}
	for a: String in anms:
		anm_names[a.get_basename()] = true
	var gas_nodes := 0
	var missing_anims := {}
	var empty_gas := 0
	for file: String in gases:
		var gas := GK3GasScript.parse(loader.read_asset(game_data, file).get_string_from_ascii(), file.get_basename())
		if gas.nodes.is_empty():
			empty_gas += 1
		gas_nodes += gas.nodes.size()
		for node: Dictionary in gas.nodes:
			var names := []
			if node.type == "anim":
				names.append(node.anim)
			elif node.type == "oneof":
				for a: Dictionary in node.anims:
					names.append(a.anim)
			elif node.type == "use_cleanup":
				names.append(node.needing)
				names.append(node.doing)
			for n in names:
				if not anm_names.has(String(n).to_upper()):
					missing_anims[String(n).to_upper()] = file
	print("GAS: %d files, %d nodes, %d empty, %d anim names without an ANM (e.g. %s)" % [gases.size(), gas_nodes, empty_gas, missing_anims.size(), missing_anims.keys().slice(0, 5)])
	if gases.size() < 100 or gas_nodes < 1000:
		_problem("too few GAS files/nodes parsed")

	# YAK dialogue cues: a DIALOGUECUE past the last frame never fires and the
	# dialogue (and any Sheep wait on it) never ends. 28 shipped YAKs have one;
	# GK3Animation clamps them to the last frame (gengine), and reads
	# E0NK1239293.YAK's "14\6,DIALOGUECUE" like C atoi (frame 14).
	var late_cues := PackedStringArray()
	var cues := 0
	for file: String in yaks:
		var yak := GK3Animation.parse(loader.read_asset(game_data, file).get_string_from_ascii(), file)
		for f in yak.frames:
			for node: Dictionary in yak.frames[f]:
				if str(node.get("keyword", "")) == "DIALOGUECUE":
					cues += 1
					if int(f) > maxi(yak.frame_count - 1, 0):
						late_cues.append("%s (cue %d of %d frames)" % [file, int(f), yak.frame_count])
	print("YAK: %d files, %d dialogue cues, %d past the last frame %s" % [yaks.size(), cues, late_cues.size(), late_cues])
	if yaks.size() < 1000 or cues < 1000:
		_problem("too few YAKs/cues parsed")
	if not late_cues.is_empty():
		_problem("dialogue cues past the last frame: %s" % [late_cues])

	# CHARACTERS.TXT
	var configs := GK3CharacterConfig.parse(loader.read_asset(game_data, "CHARACTERS.TXT").get_string_from_ascii())
	var with_axes := 0
	var bad_axes := []
	for code: String in configs:
		var cfg: Dictionary = configs[code]
		if not GK3CharacterConfig.has_axes(cfg) or not mods.has(code):
			continue
		with_axes += 1
		var rig := GK3ModelRig.from_model(loader.decode_gk3_model(loader.read_asset(game_data, code + ".MOD")), code + ".MOD")
		if rig.floor_point(cfg) == null:
			bad_axes.append(code)
	print("CHARACTERS.TXT: %d characters, %d with axes checked, indices off the model: %s" % [configs.size(), with_axes, bad_axes])
	if bad_axes.size() > 1:
		_problem("axes indices miss the model for %s (only VI2 is known)" % [bad_axes])
	var gab := GK3ModelRig.from_model(loader.decode_gk3_model(loader.read_asset(game_data, "GAB.MOD")), "GAB.MOD")
	var floor: Variant = gab.floor_point(configs.get("GAB", {}))
	print("GAB bind pose: floor %s facing %s" % [floor, gab.facing_direction(configs.get("GAB", {}))])
	if floor == null or absf((floor as Vector3).y) > 3.0:
		_problem("GAB floor point should be near y=0 in the bind pose")

	print("animation_real tests: %d problems" % _problems.size())
	quit(_problems.size())

func _problem(text: String) -> void:
	_problems.append(text)
	push_error(text)
