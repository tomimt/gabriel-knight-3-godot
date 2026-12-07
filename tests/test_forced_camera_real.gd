extends SceneTree

# SetForcedCameraCuts lasts for one scene: gengine gives each Scene its own
# GameCamera (Scene.cpp, mCamera = new GameCamera()). DU1_ALL PlaceEgo forces
# cinematic cuts and never clears them; leaving the dumbwaiter for R27 must
# give the player camera back. Needs the real GOG data (DataDir).
# Run with: godot --headless --path <project> --script res://tests/test_forced_camera_real.gd

var checks := 0
var failures := 0
var scene: Node
var elapsed := 0.0
var stage := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	scene = (load("res://scenes/interpreter.tscn") as PackedScene).instantiate()
	scene.set("start_location", "DU1")
	scene.set("start_timeblock", "210A")
	root.add_child.call_deferred(scene)

func _finish() -> void:
	print("forced camera tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _process(delta: float) -> bool:
	elapsed += delta
	if stage == 0 and elapsed > 8.0:
		stage = 1
		check(str(root.get_node("GameProgress").get_location()).to_upper() == "DU1", "starts in the dumbwaiter")
		check(bool(scene.forced_camera_cuts) and scene.is_camera_locked(), "DU1 PlaceEgo forces camera cuts")
		# Unlocked from R27's side, platform up: SOUTH_EXIT_DOOR OPEN -> SetLocation("R27").
		root.get_node("GameProgress").set_noun_verb_count("DUMB_WAITER_LOCK_R27", "USE", 1)
		check(scene.scene_logic.actions.execute_action("SOUTH_EXIT_DOOR", "OPEN"), "door action runs")
	elif stage == 1 and elapsed > 14.0:
		stage = 2
		check(str(root.get_node("GameProgress").get_location()).to_upper() == "R27", "moved to R27")
		check(not scene.scene_logic.actions.is_action_playing(), "no action left playing")
		check(not bool(scene.forced_camera_cuts), "forced cuts reset with the scene")
		check(not scene.is_camera_locked(), "player camera free in R27")
		_finish()
	elif elapsed > 60.0:
		check(false, "timed out")
		_finish()
	return false
