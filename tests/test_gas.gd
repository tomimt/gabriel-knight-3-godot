extends SceneTree

# Standalone checks for scripts/gas_script.gd, gas_player.gd and
# fidget_controller.gd with synthetic GAS text and fake animations.
# Run with: godot --headless --path <project> --script res://tests/test_gas.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("gas tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

const EMILIO := """USES CLEANUP EmlLbyOpnPaper emllbyclspaper
USES CLEANUP emllbyfignews emllbyclspaper

ANIM emllbyopnpaper

LABEL Start
ONEOF emllbyfignews, FALSE, 80
ONEOF emllbyspypaper, FALSE, 10

ANIM emllbyfignews

GOTO Start
"""

const JEAN := """// Standing Default-> (Standing Default, WalkIdle)
WHENNOLONGERNEAR Gabriel, 100, RESTART
USES CLEANUP jealbydeskfig3, jealbydeskturn
LABEL START
ANIM jealbydeskfig3
WAIT 2 4
GOTO START
LABEL RESTART
ANIM jealbydeskturn
NEWIDLE jeaWalkIdle.gas
"""

const VARS := """SET A 0
LABEL TOP
INC A
IF A < 3 TOP
ANIM done_anim
WALKTO TO_DESK
WALKTO 1 2 3
CHOOSEWALK P1 P2
DLG 1E4401IBI1
LOCATION LBY
USETALK IPOS TO_DESK jeaturn
USE NEWIDLE other.gas
USE CLEARFLAG SomeFlag
"""

var anims := []          # [name, done] started
var walked := []

func _player(gas_text: String) -> GK3GasPlayer:
	anims.clear()
	walked.clear()
	var p := GK3GasPlayer.new()
	p.rng.seed = 12345
	p.start_animation = func(anim: String, _moving: bool, done: Callable) -> bool:
		if anim == "missing":
			return false
		anims.append([anim, done])
		return true
	p.play(GK3GasScript.parse(gas_text, "TEST"))
	return p

func _finish_last() -> void:
	var entry: Array = anims.back()
	(entry[1] as Callable).call()

func _names() -> Array:
	return anims.map(func(e: Array) -> String: return String(e[0]).to_lower())

func _run() -> void:
	var emilio := GK3GasScript.parse(EMILIO, "EMILIO")
	_check(emilio.nodes.size() == 6, "nodes: 2 cleanups, anim, oneof (2 options), anim, goto (got %d)" % emilio.nodes.size())
	_check(emilio.nodes[3].type == "oneof" and emilio.nodes[3].anims.size() == 2 and emilio.nodes[3].anims[0].random == 80, "consecutive ONEOFs form one node with chances")
	_check(emilio.nodes[5].type == "goto" and emilio.nodes[5].index == 3, "GOTO resolves its label (case-insensitive)")
	var vars := GK3GasScript.parse(VARS, "VARS")
	var types := vars.nodes.map(func(n: Dictionary) -> String: return n.type)
	_check(types == ["set", "inc", "if", "anim", "walkto", "walkto", "choosewalk", "dialogue", "location", "use_ipos", "use_newidle", "use_clearflag"], "all command types parse (got %s)" % [types])
	_check(vars.nodes[2].op == "<" and vars.nodes[2].index == 1 and vars.nodes[5].position == Vector3(1, 2, 3) and vars.nodes[9].for_talk, "IF/WALKTO xyz/USETALK details")
	# GAS LOOKAT <target> [components = E] [seconds = 2] (GK3.exe FUN_0042e7f9); STOPLOOKAT.
	var looks := GK3GasScript.parse("lookat MOSELY EH 10
LOOKAT Grace
STOPLOOKAT
", "LOOK")
	_check(looks.nodes.size() == 3 and looks.nodes[0].type == "lookat" and looks.nodes[0].target == "MOSELY" and looks.nodes[0].components == "EH" and looks.nodes[0].seconds == 10.0, "LOOKAT with components and seconds")
	_check(looks.nodes[1].components == "E" and looks.nodes[1].seconds == 2.0 and looks.nodes[2].type == "stoplookat", "LOOKAT defaults, STOPLOOKAT")
	var look_calls := []
	var lp := GK3GasPlayer.new()
	lp.look_at = func(target: String, components: String, seconds: float) -> void: look_calls.append([target, components, seconds])
	lp.stop_look_at = func() -> void: look_calls.append(["stop"])
	lp.play(looks)
	_check(look_calls.slice(0, 3) == [["MOSELY", "EH", 10.0], ["Grace", "E", 2.0], ["stop"]], "LOOKAT/STOPLOOKAT run without waiting (got %s)" % [look_calls.slice(0, 3)])

	# Emilio: open paper, then fidget forever; stop -> close-paper cleanup.
	var p := _player(EMILIO)
	_check(_names() == ["emllbyopnpaper"], "first ANIM plays and waits for its finish")
	_finish_last()
	_check(anims.size() == 2 and _names()[1] in ["emllbyfignews", "emllbyspypaper", "emllbyfignews"], "after it: a ONEOF pick (or skipped by chance) then the next ANIM")
	for i in 6:
		_finish_last()
	_check(anims.size() >= 6, "GOTO Start loops")
	var stopped := [false]
	var before := anims.size()
	var current := String(anims.back()[0]).to_lower()
	p.stop(func() -> void: stopped[0] = true)
	if current == "emllbyfignews":
		_check(not stopped[0] and anims.size() == before, "stop waits for the current fidget anim before its cleanup")
		(anims[before - 1][1] as Callable).call()   # current anim ends
		_check(String(anims.back()[0]).to_lower() == "emllbyclspaper", "cleanup started after the anim ended")
		_finish_last()
	_check(stopped[0] and not p.is_playing(), "stop finishes after cleanups")

	# Jean: WAIT timer, WHENNOLONGERNEAR jump, NEWIDLE switch.
	var far := [false]
	p = _player(JEAN)
	p.distance = func(noun: String, _other: String) -> float: return 500.0 if far[0] else 20.0
	var loaded := []
	p.load_gas = func(n: String) -> GK3GasScript:
		loaded.append(n)
		return GK3GasScript.parse("ANIM walkidle", n)
	_check(_names() == ["jealbydeskfig3"], "Jean starts fidgeting")
	_finish_last()
	_check(anims.size() == 1, "WAIT 2..4 holds")
	p.update(1.0)
	_check(anims.size() == 1, "still waiting after 1 s")
	p.update(3.5)
	_check(anims.size() == 2, "WAIT over -> loops back to the fidget")
	far[0] = true
	p.update(0.01)
	_finish_last()
	_check(_names().back() == "jealbydeskturn", "WHENNOLONGERNEAR jumps to RESTART when Gabriel walks away")
	_finish_last()
	_check(loaded == ["jeaWalkIdle.gas"] and _names().back() == "walkidle", "NEWIDLE switches script")

	# Variables + missing anim + unimplemented walk/dialogue continue.
	p = _player(VARS)
	_check(_names() == ["done_anim"], "SET/INC/IF loop runs three times, then ANIM")
	_finish_last()
	_check(p.is_playing() and anims.size() == 2 and _names()[1] == "done_anim", "walk/dialogue without host support continue; script wraps around")

	# Missing anims don't stall; chance 0 skips.
	p = _player("ANIM missing\nANIM never, FALSE, 0\nANIM real\n")
	_check(_names() == ["real"], "missing / 0%% anims are skipped")

	# Interrupt: cleanup, clear flag, new idle, then resume.
	p = _player("USE CLEANUP fig cleanup_anim\nUSE CLEARFLAG Busy\nUSE NEWIDLE calm.gas\nANIM fig\nANIM second\n")
	var cleared := []
	var idles := []
	p.clear_flag = func(f: String) -> void: cleared.append(f)
	p.set_idle = func(g: String) -> void: idles.append(g)
	var interrupted := [false]
	p.interrupt(false, func() -> void: interrupted[0] = true)
	_check(not interrupted[0], "interrupt waits for the current anim")
	(anims[0][1] as Callable).call()
	_check(_names().back() == "cleanup_anim", "then plays the cleanup")
	_finish_last()
	_check(interrupted[0] and cleared == ["Busy"] and idles == ["calm.gas"], "clear flag + new idle, callback fired")
	_check(_names().back() == "second", "script resumes after the interrupt")
	# A player that never played a script (a conversation participant whose
	# fidget never started) interrupts at once, for talk too.
	var fresh := GK3GasPlayer.new()
	var fresh_done := [0]
	fresh.interrupt(true, func() -> void: fresh_done[0] += 1)
	fresh.interrupt(false, func() -> void: fresh_done[0] += 1)
	_check(fresh_done[0] == 2, "interrupt before any script finishes right away")

	# Fidget controller slots.
	var c := GK3FidgetController.new()
	c.player = _player("")
	var plays := []
	c.load_gas = func(n: String) -> GK3GasScript:
		plays.append(n)
		return GK3GasScript.parse("ANIM %s_anim" % n, n)
	c.slots[GK3FidgetController.IDLE] = "idle1"
	c.start(GK3FidgetController.IDLE)
	_check(c.active == GK3FidgetController.IDLE and plays == ["idle1"], "start idle plays the idle slot")
	c.start(GK3FidgetController.TALK)
	_check(c.active == GK3FidgetController.IDLE, "an empty talk slot doesn't replace idle")
	c.set_slot(GK3FidgetController.IDLE, "idle2")
	_check(plays == ["idle1", "idle2"], "changing the active slot replays it (CheckUpdateActiveFidget)")
	c.set_slot(GK3FidgetController.IDLE, "")
	_check(c.active == GK3FidgetController.NONE and not c.player.is_playing(), "clearing the active slot stops the fidget")
