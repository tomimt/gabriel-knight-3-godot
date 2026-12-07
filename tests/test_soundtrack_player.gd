extends SceneTree

# Checks for GK3SoundtrackPlayer: .STK parsing (GK3.exe FUN_0051bf91 /
# FUN_0051b52b / FUN_0051ba55 / FUN_0051c063), stop methods (FUN_0051b2ef) and
# node playback (gengine SoundtrackPlayer). Synthetic soundtracks; fake sounds.
# Run with: godot --headless --path <project> --script res://tests/test_soundtrack_player.gd

var checks := 0
var failures := 0
var started: Array = []    # [name, from_seconds]
var stopped: Array = []    # [name, fade_seconds]
var lengths := { "A": 2.0, "B": 3.0, "C": 1.0, "LOOP": 5.0 }

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_parse()
	_test_sequence()
	_test_repeat_and_end()
	_test_random_and_wait()
	_test_loop_and_stop()
	_test_non_looping()
	_test_prs_pick()
	_test_save_load()
	print("soundtrack_player tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _player() -> GK3SoundtrackPlayer:
	started.clear()
	stopped.clear()
	var p := GK3SoundtrackPlayer.new()
	p.rng.seed = 1
	p.start_sound = func(node: Dictionary, _type: String, from: float) -> Dictionary:
		var key := str(node.name).to_upper()
		if not lengths.has(key):
			return {}
		started.append([key, from])
		return { "handle": key, "duration": lengths[key] }
	p.stop_sound = func(handle: Variant, fade: float) -> void:
		stopped.append([str(handle), fade])
	return p

func _names() -> Array:
	return started.map(func(e: Array) -> String: return str(e[0]))

func _test_parse() -> void:
	var stk := GK3SoundtrackPlayer.parse("""
[SoundTrack]
SoundType=Ambient
// a comment
[SOUND]
Name=A
Volume=50.5
Repeat=2
Random=40
FadeInMS=100
StopMethod=1
FadeOutMS=250
[Wait]
MinWaitMS=1000
MaxWaitMS=3000
[SOUND]
Name=LOOP
Loop=1
[SOUND]
Name=B
3D=1
MinDist=100
X=1
Y=2
Z=3
Follow=dog
[SOUND]
Name=C
3D=1
MinDist=200
MaxDist=50
[PRS]
Name=A
Repeat=5
[PRS]
Name=B
[SOUND]
[PRS]
Name=C
""")
	check(stk.sound_type == "Ambient", "SoundType")
	var nodes: Array = stk.nodes
	check(nodes.size() == 6, "node count (a nameless SOUND adds no node): %d" % nodes.size())
	var a: Dictionary = nodes[0]
	check(a.kind == "sound" and a.name == "A" and is_equal_approx(a.volume, 50.5), "sound A")
	check(a.repeat == 2 and a.random == 40 and a.fade_in_ms == 100, "A keys")
	check(a.stop_method == GK3SoundtrackPlayer.StopMethod.FADE_OUT and a.fade_out_ms == 250, "A fades out")
	check(not a.is_3d and a.min_dist == 60.0 and a.max_dist == 840.0, "2D defaults")
	var w: Dictionary = nodes[1]
	check(w.kind == "wait" and w.min_ms == 1000 and w.max_ms == 3000 and w.repeat == 0 and w.random == 100, "wait")
	check(nodes[2].loop and nodes[2].stop_method == GK3SoundtrackPlayer.StopMethod.IMMEDIATE, "loop -> immediate stop")
	check(nodes[2].volume == 100.0 and nodes[2].random == 100, "sound defaults")
	var b: Dictionary = nodes[3]
	check(b.is_3d and b.min_dist == 100.0 and b.max_dist == 101.0, "MaxDist defaults to MinDist + 1")
	check(b.position == Vector3(1, 2, 3) and b.follow == "dog", "3D position, follow")
	check(b.stop_method == GK3SoundtrackPlayer.StopMethod.PLAY_TO_END, "default stop: play to end")
	check(nodes[4].max_dist == 600.0, "MaxDist < MinDist -> MinDist * 3")
	var prs: Dictionary = nodes[5]
	check(prs.kind == "prs" and prs.sounds[0].repeat == 0, "PRS group, repeat cleared")
	check(prs.sounds.size() == 3, "a nameless SOUND doesn't split the PRS group (FUN_0051c033 adds nothing)")

func _test_sequence() -> void:
	var p := _player()
	var stk := GK3SoundtrackPlayer.parse("[SOUND]\nName=A\n[SOUND]\nName=B\n")
	p.play("Music.stk", stk)
	check(_names() == ["A"], "first node plays at once")
	check(p.is_playing("MUSIC") and p.playing_names() == PackedStringArray(["MUSIC"]), "name lookup")
	p.play("music", stk)
	check(started.size() == 1, "playing again is ignored")
	p.advance(1.9)
	check(started.size() == 1, "waits for the sound")
	p.advance(0.2)
	check(_names() == ["A", "B"], "next node after the sound's length")
	p.advance(3.0)
	check(_names() == ["A", "B", "A"], "wraps around")
	p.stop("MUSIC")
	check(stopped.is_empty() and not p.is_playing("music"), "play-to-end sound is left to finish")

func _test_repeat_and_end() -> void:
	var p := _player()
	p.play("r", GK3SoundtrackPlayer.parse("[SOUND]\nName=A\nRepeat=1\n[SOUND]\nName=C\nRepeat=2\n"))
	for i in 20:
		p.advance(0.5)
	check(_names() == ["A", "C", "C"], "repeat limits: %s" % [_names()])
	check(not p.is_playing("r"), "all nodes at their limits -> soundtrack ends")

func _test_random_and_wait() -> void:
	var p := _player()
	p.play("w", GK3SoundtrackPlayer.parse("[SOUND]\nName=A\nRandom=0\n[WAIT]\nMinWaitMS=500\n[SOUND]\nName=C\n"))
	check(started.is_empty(), "Random=0 never plays")
	p.advance(0.01)
	p.advance(0.4)
	check(started.is_empty(), "fixed wait 500 ms")
	p.advance(0.2)
	check(_names() == ["C"], "after the wait")
	# Random ranges stay inside min..max.
	var q := _player()
	var waits := {}
	for seed_value in 30:
		q.rng.seed = seed_value
		var ms: float = q._execute(GK3SoundtrackPlayer.Playing.new(), { "kind": "wait", "min_ms": 100, "max_ms": 200, "random": 100 })
		waits[ms >= 100.0 and ms <= 200.0] = true
	check(waits.size() == 1 and waits.has(true), "wait range")
	var odd: float = q._execute(GK3SoundtrackPlayer.Playing.new(), { "kind": "wait", "min_ms": 300, "max_ms": 200, "random": 100 })
	check(odd == 300.0, "min > max -> min")

func _test_loop_and_stop() -> void:
	var p := _player()
	p.play("l", GK3SoundtrackPlayer.parse("[SOUND]\nName=LOOP\nLoop=1\n[SOUND]\nName=A\n"))
	p.advance(60.0)
	check(_names() == ["LOOP"], "a looping sound holds the list")
	p.stop("l")
	check(stopped == [["LOOP", 0.0]], "loop stops immediately")
	var silent := _player()
	silent.play("s", GK3SoundtrackPlayer.parse("[SOUND]
Name=LOOP
Loop=1
Random=0
[SOUND]
Name=A
"))
	silent.advance(60.0)
	check(started.is_empty(), "a looping node whose roll failed stays silent")
	var f := _player()
	f.play("f", GK3SoundtrackPlayer.parse("[SOUND]\nName=A\nStopMethod=1\nFadeOutMS=750\n"))
	f.stop_all()
	check(stopped == [["A", 0.75]], "fade-out stop")
	var g := _player()
	g.play("g", GK3SoundtrackPlayer.parse("[SOUND]\nName=A\nStopMethod=1\n"))
	g.stop("g")
	check(stopped == [["A", 0.0]], "fade-out without a time stops at once")
	var h := _player()
	h.play("h", GK3SoundtrackPlayer.parse("[SOUND]\nName=A\n"))
	h.stop("h", true)
	check(stopped == [["A", 0.0]], "forced stop cuts play-to-end")
	var m := _player()
	m.play("m", GK3SoundtrackPlayer.parse("[SOUND]\nName=MISSING\n[SOUND]\nName=A\n"))
	m.advance(0.01)
	check(_names() == ["A"], "a missing sound is skipped")

func _test_non_looping() -> void:
	var p := _player()
	p.play("t", GK3SoundtrackPlayer.parse("[SOUND]\nName=A\n[SOUND]\nName=C\n"), true)
	for i in 20:
		p.advance(0.5)
	check(_names() == ["A", "C"], "non-looping plays one pass")
	check(not p.is_playing("t"), "then ends")

func _test_prs_pick() -> void:
	var p := _player()
	var stk := GK3SoundtrackPlayer.parse("[PRS]\nName=A\n[PRS]\nName=B\n[PRS]\nName=C\n")
	var seen := {}
	for seed_value in 40:
		p.rng.seed = seed_value
		started.clear()
		p.stop_all(true)
		p.play("p", stk)
		seen[_names()[0]] = true
	check(seen.size() == 3, "PRS picks among all its sounds: %s" % [seen.keys()])

func _test_save_load() -> void:
	var p := _player()
	var stk := GK3SoundtrackPlayer.parse("[SOUND]\nName=A\nRepeat=3\n[SOUND]\nName=B\n")
	p.play("s", stk)
	p.advance(2.0)     # A done once, B starts
	p.advance(0.1)     # B playing for 0.1 s
	var state := p.get_state()
	check(state.size() == 1 and state[0].index == 1 and state[0].counts[0] == 1, "saved node and counts")
	var q := _player()
	q.set_state(state, { "S": stk })
	check(started.size() == 1 and started[0][0] == "B" and absf(float(started[0][1]) - 0.1) < 0.01, "resumes B at 0.1 s")
	q.advance(2.95)
	check(_names() == ["B", "A"], "then continues: %s" % [_names()])
	var r := _player()
	r.set_state([{ "name": "s", "index": -1 }], { "S": stk })
	r.advance(0.01)
	check(_names() == ["A"], "name-only entry starts from the top")
