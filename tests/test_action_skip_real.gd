extends SceneTree

# Esc skip in the real interpreter (R25 110A, real GOG data at DataDir):
# - "action" mode: a 60 s Sheep timer + walk + dialogue action, and a shipped
#   NVC dialogue action, end within a couple of frames; no sounds or captions
#   are left behind (gengine ActionManager::PerformPendingActionSkip).
# - "line" mode: Esc ends one YAK line and the dialogue goes on.
# Run with: godot --headless --path <project> --script res://tests/test_action_skip_real.gd

var checks := 0
var failures := 0
var scene: Node
var settings: Node
var elapsed := 0.0
var stage := 0
var mark := 0.0
var old_mode := "action"

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	scene = (load("res://scenes/interpreter.tscn") as PackedScene).instantiate()
	scene.set("start_location", "R25")
	scene.set("start_timeblock", "110A")
	root.add_child.call_deferred(scene)

func _finish() -> void:
	if settings != null:
		settings.esc_skip = old_mode   # don't change the user's saved choice
	print("action skip tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _esc() -> void:
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = KEY_ESCAPE
	ev.physical_keycode = KEY_ESCAPE
	scene._input(ev)

func _actions() -> GK3ActionManager:
	return scene.scene_logic.actions

func _playing_sounds() -> int:
	var n := 0
	for p in get_root().get_tree().get_nodes_in_group("gk3_sounds"):
		if p.has_meta("started_msec") and p.is_playing():
			n += 1
	return n

# Three shipped one-line VO / dialogue calls, chained into one Sheep action.
func _dialogue_script() -> String:
	var re := RegEx.new()
	re.compile("(?i)wait\\s+Start(VoiceOver|Dialogue)\\s*\\(\\s*\"[^\"]+\"\\s*,\\s*1\\s*\\)")
	var calls := PackedStringArray()
	for noun in _actions()._actions:
		for verb in _actions()._actions[noun]:
			for case_key in _actions()._actions[noun][verb]:
				var m := re.search(str(_actions()._actions[noun][verb][case_key].get("script_text", "")))
				if m != null and not calls.has(m.get_string()):
					calls.append(m.get_string())
				if calls.size() == 3:
					return "; ".join(calls)
	return ""

func _run_dialogue_action() -> bool:
	var text := _dialogue_script()
	print("dialogue action: %s" % text)
	return text != "" and _actions().execute_custom_action("GABRIEL", "THINK", "ALL", text)

func _process(delta: float) -> bool:
	elapsed += delta
	match stage:
		0:
			if elapsed > 10.0 and scene.scene_logic != null and scene.scene_logic.is_ready() and not _actions().is_action_playing():
				settings = root.get_node_or_null("GameSettings")
				old_mode = str(settings.esc_skip)
				settings.esc_skip = "action"
				var pos_name := ""
				for k in scene.scene_positions:
					pos_name = str(k)
					break
				var text := "wait SetTimerSeconds(60); wait WalkTo(\"GABRIEL\", \"%s\"); SetFlag(\"SkipTestDone\")" % pos_name
				check(_actions().execute_custom_action("GABRIEL", "LOOK", "ALL", text), "custom 60 s action runs")
				stage = 1
				mark = elapsed
		1:
			if elapsed - mark > 0.5:
				check(_actions().is_action_playing(), "custom action still running before Esc")
				_esc()
				stage = 2
				mark = elapsed
		2:
			if not _actions().is_action_playing() or elapsed - mark > 5.0:
				check(not _actions().is_action_playing(), "Esc ended the 60 s action (%.2f s)" % (elapsed - mark))
				check(elapsed - mark < 1.0, "within a second")
				check(bool(root.get_node("GameProgress").get_flag("SkipTestDone")), "the action ran to its end")
				check(not scene._action_skipping, "skip finished")
				if not _run_dialogue_action():
					check(false, "dialogue action runs")
					_finish()
					return false
				stage = 3
				mark = elapsed
		3:
			if elapsed - mark > 1.5:
				var talking: bool = scene.dialogue_manager != null and scene.dialogue_manager.is_playing()
				check(_actions().is_action_playing(), "dialogue action playing")
				_esc()
				stage = 4
				mark = elapsed
				if not talking:
					print("note: no line playing yet at Esc")
		4:
			if not _actions().is_action_playing() or elapsed - mark > 10.0:
				check(not _actions().is_action_playing(), "Esc ended the dialogue action (%.2f s)" % (elapsed - mark))
				check(_playing_sounds() == 0, "no action sounds left")
				check(scene.dialogue_manager == null or not scene.dialogue_manager.is_playing(), "dialogue finished")
				# One-line mode on the same action.
				settings.esc_skip = "line"
				_run_dialogue_action()
				stage = 5
				mark = elapsed
		5:
			if scene._get_animator()._states.any(func(s: Dictionary) -> bool: return s.get("is_yak", false) and not s.done):
				var before := str(scene._get_animator()._states.filter(func(s: Dictionary) -> bool: return s.get("is_yak", false) and not s.done).back().anim.name)
				_esc()
				var yaks: Array = scene._get_animator()._states.filter(func(s: Dictionary) -> bool: return s.get("is_yak", false) and not s.done)
				var after := str(yaks.back().anim.name) if not yaks.is_empty() else ""
				check(after != before, "line mode: Esc moved past %s (now %s)" % [before, after])
				check(_actions().is_action_playing(), "line mode: the action goes on")
				_finish()
			elif elapsed - mark > 10.0:
				check(false, "line mode: no YAK started")
				_finish()
	if elapsed > 90.0:
		check(false, "timed out at stage %d" % stage)
		_finish()
	return false
