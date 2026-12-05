extends RefCounted
class_name GK3GasPlayer

# GK3GasPlayer — runs a GK3GasScript for one actor or prop (gengine GasPlayer +
# GasNodes). Nodes execute in order; each returns how long to wait: 0 = go on,
# > 0 = seconds, -1 = until a callback (anim/walk/dialogue finished). Callbacks
# carry an execution counter so stale ones (after a jump or new script) are
# ignored. The host provides the world through callables:
#   start_animation(anim, moving, done) -> bool   (false: anim missing, continue)
#   walk_to(position_name, position, done) -> bool (false: can't walk, continue)
#   distance(noun, other_noun) -> float           (< 0 if unknown; other "" = self)
#   play_dialogue(yak, done) -> bool
#   clear_flag(flag), set_location(location), set_idle(gas_name), load_gas(name)
#   look_at(target, components, seconds) / stop_look_at()   (GAS LOOKAT / STOPLOOKAT)

var owner_name := ""
var start_animation := Callable()
var walk_to := Callable()
var distance := Callable()
var play_dialogue := Callable()
var clear_flag := Callable()
var set_location := Callable()
var set_idle := Callable()
var load_gas := Callable()
var look_at := Callable()
var stop_look_at := Callable()
var rng := RandomNumberGenerator.new()

var gas: GK3GasScript = null
var _node_index := -1
var _timer := 0.0
var _counter := 0
var _paused := false
var _next_while_paused := false
var _vars := {}
var _distance_conditions := []    # [node, met]
var _current_anim := ""
var _anim_playing := false
var _anim_done_callback := Callable()
# Interrupt config (cleanups/ipos/newidle/clearflag). Filled from the start:
# interrupt() can run before any script played (a conversation participant
# whose fidget never started).
var _config := _empty_config()
var _talk_config := _empty_config()


static func _empty_config() -> Dictionary:
	return { "cleanups": {}, "position": "", "anim": "", "new_idle": "", "clear_flag": "" }

func is_playing() -> bool:
	return gas != null

func play(script: GK3GasScript) -> void:
	if script == gas:
		return
	gas = script
	_counter += 1
	_node_index = -1
	_timer = 0.0
	_paused = false
	_next_while_paused = false
	_current_anim = ""
	_anim_playing = false
	_anim_done_callback = Callable()
	_vars = {}
	_distance_conditions = []
	_config = _empty_config()
	_talk_config = _empty_config()
	if gas != null:
		_process_next_node()

# gengine GasPlayer::Stop: stop the script, then run cleanup anims for the
# current anim (e.g. close the newspaper) before `done`.
func stop(done := Callable()) -> void:
	gas = null
	_counter += 1
	_perform_cleanups(false, done)

func pause() -> void:
	if not _paused:
		_paused = true
		_next_while_paused = false

func resume() -> void:
	if _paused:
		_paused = false
		if _next_while_paused:
			_next_while_paused = false
			_process_next_node()

# gengine GasPlayer::Interrupt (before ego talks to/walks with the actor):
# cleanups, clear flag, walk to the interrupt position, interrupt anim, new idle.
func interrupt(for_talk: bool, done := Callable()) -> void:
	pause()
	_perform_cleanups(for_talk, func() -> void:
		var flag := str(_pick(for_talk, "clear_flag"))
		if flag != "" and clear_flag.is_valid():
			clear_flag.call(flag)
		_walk_to_interrupt_pos(for_talk, func() -> void:
			var new_idle := str((_talk_config if for_talk else _config).get("new_idle", ""))
			if new_idle != "" and set_idle.is_valid():
				set_idle.call(new_idle)
			if done.is_valid():
				done.call()
			resume()
			# The interrupted node's callback was invalidated by the cleanup; if
			# nothing is pending, carry on with the script (gengine would stall
			# here unless a new idle replaced the script).
			if gas != null and not _anim_playing and _timer <= 0.0:
				_process_next_node()))

func update(delta: float) -> void:
	if gas == null or _paused:
		return
	if _timer > 0.0:
		_timer -= delta
		if _timer <= 0.0:
			_process_next_node()
	_check_distance_conditions()

func _next_node(for_counter: int) -> void:
	if for_counter == _counter:
		_process_next_node()

func _process_next_node() -> void:
	if gas == null or gas.nodes.is_empty():
		_timer = 0.0
		return
	if _paused:
		_next_while_paused = true
		return
	for _i in 500:
		if gas == null:
			break
		_node_index = (_node_index + 1) % gas.nodes.size()
		_counter += 1
		_timer = _execute(gas.nodes[_node_index])
		if _timer != 0.0:
			break

func _execute(node: Dictionary) -> float:
	match str(node.type):
		"anim":
			return _execute_anim(node)
		"oneof":
			var anims: Array = node.anims
			if anims.is_empty():
				return 0.0
			return _execute_anim(anims[rng.randi_range(0, anims.size() - 1)])
		"wait":
			if rng.randi_range(1, 100) > int(node.random):
				return 0.0
			var mn: float = node.min
			var mx: float = node.max
			if is_equal_approx(mn, mx) or mx < mn:
				return mn
			return rng.randf_range(mn, mx)
		"goto":
			_node_index = int(node.index) - 1
		"set":
			_vars[node.var] = int(node.value)
		"inc":
			_vars[node.var] = int(_vars.get(node.var, 0)) + 1
		"dec":
			_vars[node.var] = int(_vars.get(node.var, 0)) - 1
		"if":
			var v := int(_vars.get(node.var, 0))
			var op := str(node.op)
			var met: bool = (op == "=" and v == int(node.value)) or (op == "<" and v < int(node.value)) or (op == ">" and v > int(node.value))
			if met:
				_node_index = int(node.index) - 1
		"walkto", "choosewalk":
			var position_name := str(node.get("position_name", ""))
			if node.type == "choosewalk":
				var options: Array = node.positions
				if options.is_empty():
					return 0.0
				position_name = str(options[rng.randi_range(0, options.size() - 1)])
			var counter := _counter
			if walk_to.is_valid() and walk_to.call(position_name, node.get("position", Vector3.ZERO), func() -> void: _next_node(counter)):
				return -1.0
		"use_ipos":
			var cfg := _talk_config if node.for_talk else _config
			cfg.position = str(node.position_name)
			cfg.anim = str(node.anim)
		"use_cleanup":
			var cfg := _talk_config if node.for_talk else _config
			cfg.cleanups[str(node.needing).to_lower()] = str(node.doing)
		"use_newidle":
			(_talk_config if node.for_talk else _config).new_idle = str(node.gas)
		"use_clearflag":
			(_talk_config if node.for_talk else _config).clear_flag = str(node.flag)
		"newidle":
			var next_gas: GK3GasScript = load_gas.call(str(node.gas)) if load_gas.is_valid() else null
			stop(func() -> void: play(next_gas))
		"whennear":
			_distance_conditions.append([node, false])
			_check_distance_conditions()
		"dialogue":
			var counter := _counter
			if play_dialogue.is_valid() and play_dialogue.call(str(node.yak), func() -> void: _next_node(counter)):
				return -1.0
		"location":
			if set_location.is_valid():
				set_location.call(str(node.location))
		"lookat":
			# GK3.exe node type 0x0c. Assumed not to wait (the node holds no wait state).
			if look_at.is_valid():
				look_at.call(str(node.target), str(node.components), float(node.seconds))
		"stoplookat":
			if stop_look_at.is_valid():
				stop_look_at.call()
	return 0.0

func _execute_anim(node: Dictionary) -> float:
	if rng.randi_range(1, 100) > int(node.random):
		return 0.0
	var counter := _counter
	if _start_anim(str(node.anim), bool(node.moving), func() -> void: _next_node(counter)):
		return -1.0
	return 0.0

func _start_anim(anim: String, moving: bool, finish: Callable) -> bool:
	if not start_animation.is_valid():
		return false
	_current_anim = anim
	_anim_playing = true
	var started: bool = start_animation.call(anim, moving, func() -> void:
		_anim_playing = false
		var waiting := _anim_done_callback
		_anim_done_callback = Callable()
		if waiting.is_valid():
			waiting.call()
		if finish.is_valid():
			finish.call())
	if not started:
		_anim_playing = false
	return started

func _check_distance_conditions() -> void:
	for condition: Array in _distance_conditions:
		var node: Dictionary = condition[0]
		var d: float = distance.call(str(node.noun), str(node.other_noun)) if distance.is_valid() else -1.0
		if d < 0.0:
			continue
		var met: bool = (d >= float(node.distance)) if node.not_near else (d <= float(node.distance))
		if met and not condition[1]:
			condition[1] = true
			_node_index = int(node.index) - 1
		elif not met and condition[1]:
			condition[1] = false

func _pick(for_talk: bool, key: String) -> Variant:
	if for_talk and str(_talk_config.get(key, "")) != "":
		return _talk_config[key]
	return _config.get(key, "")

# gengine PerformCleanups: while the current anim has a cleanup anim, wait for
# it to finish and play the cleanup (talk cleanups first, else normal ones).
func _perform_cleanups(for_talk: bool, done: Callable) -> void:
	var cleanups: Dictionary = _talk_config.get("cleanups", {}) if for_talk else {}
	if cleanups.is_empty():
		cleanups = _config.get("cleanups", {})
	var cleanup := str(cleanups.get(_current_anim.to_lower(), ""))
	if cleanup == "":
		if done.is_valid():
			done.call()
		return
	_counter += 1
	_wait_for_current_anim(func() -> void:
		if not _start_anim(cleanup, false, func() -> void: _perform_cleanups(for_talk, done)):
			_current_anim = ""
			if done.is_valid():
				done.call())

func _wait_for_current_anim(callback: Callable) -> void:
	if _anim_playing:
		_anim_done_callback = callback
	else:
		callback.call()

func _walk_to_interrupt_pos(for_talk: bool, done: Callable) -> void:
	var position_name := str(_pick(for_talk, "position"))
	var after_walk := func() -> void:
		var anim := str(_pick(for_talk, "anim"))
		if anim == "" or not _start_anim(anim, false, done):
			if done.is_valid():
				done.call()
	if position_name != "" and walk_to.is_valid() and walk_to.call(position_name, Vector3.ZERO, after_walk):
		return
	after_walk.call()
