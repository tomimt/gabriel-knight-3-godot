extends RefCounted
class_name SheepVM

# SheepVM — bytecode interpreter for compiled GK3 Sheep scripts (SheepScript).
#
# Ported from gengine SheepVM.cpp / SheepThread.cpp / SheepStack.cpp, with the
# call-kind semantics cross-checked against GK3.exe dispatcher FUN_005a0e92
# (see docs/reverse-engineering/gk3-game-logic-analysis.md).
#
# Model:
#   - SheepInstance: one live copy of a script's variables. Threads running the
#     same script share an instance while any of them is alive (so functions in
#     one script see each other's variable writes), as in gengine GetInstance.
#   - SheepThread: one execution (instruction pointer + value stack). Threads run
#     synchronously until they return, block at the end of a wait block, or yield.
#   - Wait blocks: inside BeginWait..EndWait, waitable sysfuncs call add_wait()
#     to get a completion Callable. EndWait blocks the thread until all of them
#     have fired; the last one resumes the thread.
#   - NotifyLink: indirection between a pending completion and its thread, so a
#     thread stopped with stop_execution() ignores late completions.
#
# Deliberate deviations from gengine (bugs there, harmless here):
#   - Undeclared sysfuncs still pop their arguments (gengine returns early and
#     leaves them on the stack).
#   - A thread stopped from inside one of its own sysfunc calls is released once
#     (gengine decrements the instance reference count twice).
#
# Opcode semantics follow GK3.exe's interpreter loop FUN_005a1f5b (opcodes 0x00-0x33):
#   - Integer divide/modulo by zero and float divide by exactly 0.0 report
#     "divide by zero error" and end the thread (FUN_005a1f45; result 4 -> thread
#     state 3 -> FUN_005a1dce in FUN_005a1d5d).
#   - 0x0C reports "internal fatal error" and ends the thread; any opcode above
#     0x33 (including the compiler's breakpoint, 0x34) ends it too.
#   - Float ==/!= compare exactly.
#   - Yield parks the thread until the next tick() (gengine never resumes it).

signal thread_started(thread_id: int, name: String)
signal thread_finished(thread_id: int, name: String)

enum Op {
	SITN_SPIN = 0x00,
	YIELD = 0x01,
	CALL_SYS_V = 0x02,
	CALL_SYS_I = 0x03,
	CALL_SYS_F = 0x04,
	CALL_SYS_S = 0x05,
	BRANCH = 0x06,
	BRANCH_GOTO = 0x07,
	BRANCH_IF_ZERO = 0x08,
	BEGIN_WAIT = 0x09,
	END_WAIT = 0x0A,
	RETURN_V = 0x0B,
	INTERNAL_ERROR = 0x0C,  # FUN_005a1f5b: "internal fatal error", ends the thread
	STORE_I = 0x0D,
	STORE_F = 0x0E,
	STORE_S = 0x0F,
	LOAD_I = 0x10,
	LOAD_F = 0x11,
	LOAD_S = 0x12,
	PUSH_I = 0x13,
	PUSH_F = 0x14,
	PUSH_S = 0x15,
	POP = 0x16,
	ADD_I = 0x17,
	ADD_F = 0x18,
	SUB_I = 0x19,
	SUB_F = 0x1A,
	MUL_I = 0x1B,
	MUL_F = 0x1C,
	DIV_I = 0x1D,
	DIV_F = 0x1E,
	NEG_I = 0x1F,
	NEG_F = 0x20,
	EQ_I = 0x21,
	EQ_F = 0x22,
	NE_I = 0x23,
	NE_F = 0x24,
	GT_I = 0x25,
	GT_F = 0x26,
	LT_I = 0x27,
	LT_F = 0x28,
	GE_I = 0x29,
	GE_F = 0x2A,
	LE_I = 0x2B,
	LE_F = 0x2C,
	I_TO_F = 0x2D,
	F_TO_I = 0x2E,
	MOD = 0x2F,
	AND = 0x30,
	OR = 0x31,
	NOT = 0x32,
	GET_STRING = 0x33,
	DEBUG_BREAKPOINT = 0x34,
}

# Opcodes followed by a 4-byte operand. Everything else is a single byte.
const OPS_WITH_OPERAND := [
	Op.CALL_SYS_V, Op.CALL_SYS_I, Op.CALL_SYS_F, Op.CALL_SYS_S,
	Op.BRANCH, Op.BRANCH_GOTO, Op.BRANCH_IF_ZERO,
	Op.STORE_I, Op.STORE_F, Op.STORE_S, Op.LOAD_I, Op.LOAD_F, Op.LOAD_S,
	Op.PUSH_I, Op.PUSH_F, Op.PUSH_S, Op.I_TO_F, Op.F_TO_I,
]

# Value types (same numbering as SheepScript variables and sysimport signatures).
const VAL_VOID := 0
const VAL_INT := 1
const VAL_FLOAT := 2
const VAL_STRING := 3

const MAX_STACK := 1024          # gengine SheepStack kMaxStackSize
const FLOAT_EPSILON := 1.0e-6    # gengine Math::kEpsilon (AreEqual)
const DEFAULT_FUNCTION := "X$"   # name used for offset-0 / NVC evaluation runs


class SheepValue:
	var type := VAL_INT
	var int_value := 0
	var float_value := 0.0
	var string_value := ""

	static func make_int(v: int) -> SheepValue:
		var sv := SheepValue.new()
		sv.type = VAL_INT
		sv.int_value = v
		return sv

	static func make_float(v: float) -> SheepValue:
		var sv := SheepValue.new()
		sv.type = VAL_FLOAT
		sv.float_value = v
		return sv

	static func make_string(v: String) -> SheepValue:
		var sv := SheepValue.new()
		sv.type = VAL_STRING
		sv.string_value = v
		return sv

	func copy() -> SheepValue:
		var sv := SheepValue.new()
		sv.type = type
		sv.int_value = int_value
		sv.float_value = float_value
		sv.string_value = string_value
		return sv

	# Implicit conversions used when marshalling sysfunc args (gengine SheepValue::Get*).
	func get_int() -> int:
		match type:
			VAL_FLOAT: return int(float_value)
			VAL_STRING: return string_value.to_int()
		return int_value

	func get_float() -> float:
		match type:
			VAL_INT: return float(int_value)
			VAL_STRING: return string_value.to_float()
		return float_value

	func get_string() -> String:
		match type:
			VAL_INT: return str(int_value)
			VAL_FLOAT: return str(float_value)
		return string_value

	func is_truthy() -> bool:
		match type:
			VAL_FLOAT: return absf(float_value) > FLOAT_EPSILON
			VAL_STRING: return not string_value.is_empty()
		return int_value != 0


class SheepInstance:
	var sheep_script: SheepScript
	var variables: Array[SheepValue] = []
	var reference_count := 0

	func get_name() -> String:
		return sheep_script.script_name.get_basename() if sheep_script != null else ""


class SheepThread:
	var id := 0
	var instance: SheepInstance
	var stack: Array[SheepValue] = []
	var code_offset := 0
	var function_name := ""
	var function_start_offset := 0
	var tag := ""
	var running := false
	var blocked := false            # stopped at EndWait with waits outstanding
	var in_wait_block := false
	var wait_counter := 0
	var wait_block_code_offset := 0  # for save/restore: offset of last BeginWait
	var yielded := false
	var released := false           # instance ref + finish callback already handled
	var finish_callback := Callable()

	func get_name() -> String:
		return "%s:%s" % [instance.get_name() if instance != null else "", function_name]


class NotifyLink:
	var vm: WeakRef
	var thread: SheepThread
	var notified := true

	func on_notify() -> void:
		if notified:
			return  # completion callbacks fire once; ignore duplicates
		notified = true
		var t := thread
		thread = null
		if t != null:
			var machine: SheepVM = vm.get_ref()
			if machine != null:
				machine._remove_wait(t)


# name (lowercase) -> { name, callable, waitable }
var _sys_funcs := {}
var _instances: Array[SheepInstance] = []
var _threads := {}                  # id -> SheepThread (running or blocked only)
var _notify_links: Array[NotifyLink] = []
var _yielded: Array[SheepThread] = []
var _next_thread_id := 1
var current_thread: SheepThread = null
var _execution_error := false

# Print every executed instruction (very noisy; for debugging only).
var trace := false

# Sysfunc name -> number of calls made to it while it had no registration.
var unimplemented_calls := {}

# Safety net, not in gengine: a single run (start or resume) that executes more
# instructions than this is treated as hung and stopped, instead of freezing
# the engine. Real scripts block/yield long before this.
var max_instructions_per_run := 1_000_000


# ---- Sysfunc registry ----

# Registers a system function callable from Sheep. Args arrive already converted
# to the types the script's import declares (int/float/String); the return value
# is converted to the import's return type. Waitable functions should call
# add_wait() and invoke the returned Callable (if valid) when they complete.
func register_sys_func(func_name: String, callable: Callable, waitable := false) -> void:
	_sys_funcs[func_name.to_lower()] = { "name": func_name, "callable": callable, "waitable": waitable }

func has_sys_func(func_name: String) -> bool:
	return _sys_funcs.has(func_name.to_lower())

func flag_execution_error() -> void:
	_execution_error = true

# Tag of the currently executing thread ("" if none). Child threads started from
# sysfuncs (CallSheep etc.) should inherit it.
func get_current_tag() -> String:
	return current_thread.tag if current_thread != null else ""

# Re-tags the current thread (SetGlobalSheep / SetTopSheep move it between layers).
func set_current_tag(tag: String) -> void:
	if current_thread != null:
		current_thread.tag = tag

func get_current_script() -> SheepScript:
	if current_thread == null or current_thread.instance == null:
		return null
	return current_thread.instance.sheep_script

func get_current_function() -> String:
	return current_thread.function_name if current_thread != null else ""

func is_in_wait_block() -> bool:
	return current_thread != null and current_thread.in_wait_block

# Called by a waitable sysfunc. Returns a Callable that must be called when the
# operation completes, or an invalid Callable when the caller isn't inside a
# wait block (in which case nothing waits for it). Mirrors gengine AddWait.
func add_wait() -> Callable:
	var thread := current_thread
	if thread == null or not thread.in_wait_block:
		return Callable()
	thread.wait_counter += 1
	var link := _get_notify_link()
	link.thread = thread
	link.notified = false
	return link.on_notify


# ---- Execution ----

# Runs `function_name` from `script`. Execution proceeds synchronously until the
# function returns or blocks on a wait. `finish_callback` fires when it finishes
# (or immediately if it can't start). Returns the thread id, 0 on failure.
# The `$` suffix is added when missing (gengine CallSheep / GK3.exe FUN_004abf91).
func execute(script: SheepScript, function_name: String = "", finish_callback := Callable(), tag := "") -> int:
	if script == null:
		_call_if_valid(finish_callback)
		return 0
	var offset := 0
	var resolved := function_name
	if function_name.is_empty():
		resolved = script.get_function_at_offset(0)
		if resolved.is_empty():
			resolved = DEFAULT_FUNCTION
	else:
		resolved = _resolve_function_name(script, function_name)
		if resolved.is_empty():
			push_error("SheepVM: function '%s' not found in '%s'" % [function_name, script.script_name])
			_call_if_valid(finish_callback)
			return 0
		offset = script.get_function_offset(resolved)
	var thread := _start_execution(_get_instance(script), offset, resolved, finish_callback, tag)
	return thread.id if thread != null else 0

# Noun/verb condition evaluation: runs the script from offset 0 with variables
# 0 and 1 ($n, $v) set to the given ids, and returns the truthiness of the value
# left on the stack (gengine SheepVM::Evaluate).
func evaluate(script: SheepScript, noun := 0, verb := 0) -> bool:
	var instance := _get_instance(script)
	if instance == null:
		return false
	if instance.variables.size() > 0 and instance.variables[0].type == VAL_INT:
		instance.variables[0].int_value = noun
	if instance.variables.size() > 1 and instance.variables[1].type == VAL_INT:
		instance.variables[1].int_value = verb
	var thread := _start_execution(instance, 0, DEFAULT_FUNCTION, Callable(), "")
	if thread == null or thread.stack.is_empty():
		return false
	return thread.stack.pop_back().is_truthy()

# Stops every running thread with this tag (case-insensitive). Their finish
# callbacks still fire so systems waiting on them can continue.
func stop_execution(tag: String) -> void:
	for thread: SheepThread in _threads.values().duplicate():
		if thread.running and thread.tag.nocasecmp_to(tag) == 0:
			thread.running = false
			_release_thread(thread)

# Stops every thread (loading a save game).
func stop_all() -> void:
	for thread: SheepThread in _threads.values().duplicate():
		thread.running = false
		_release_thread(thread)
	_yielded.clear()

func is_thread_running(thread_id: int) -> bool:
	var thread: SheepThread = _threads.get(thread_id)
	return thread != null and thread.running

func is_any_thread_running() -> bool:
	for thread: SheepThread in _threads.values():
		if thread.running:
			return true
	return false

# Resumes threads that executed Yield. Call once per frame from the owner.
func tick() -> void:
	if _yielded.is_empty():
		return
	var resume := _yielded.duplicate()
	_yielded.clear()
	for thread: SheepThread in resume:
		thread.yielded = false
		if thread.running:
			_continue_execution(thread)

# Debug accessor: instance variables of the live instance for `script`, if any.
func get_live_variables(script: SheepScript) -> Array[SheepValue]:
	for instance in _instances:
		if instance.sheep_script == script and instance.reference_count > 0:
			return instance.variables
	return []


# ---- Internals ----

func _resolve_function_name(script: SheepScript, function_name: String) -> String:
	var candidates := [function_name]
	if not function_name.ends_with("$"):
		candidates.push_front(function_name + "$")
	for candidate: String in candidates:
		if script.functions.has(candidate):
			return candidate
	# GK3 data is inconsistent about case; fall back to a case-insensitive match.
	for candidate: String in candidates:
		for fname: String in script.functions:
			if fname.nocasecmp_to(candidate) == 0:
				return fname
	return ""

# ---- Save games (gengine SheepVM::OnPersist) ----

static func _value_to_array(v: SheepValue) -> Array:
	return [v.type, v.int_value, v.float_value, v.string_value]

static func _value_from_array(a: Array) -> SheepValue:
	var v := SheepValue.new()
	v.type = int(a[0])
	v.int_value = int(a[1])
	v.float_value = float(a[2])
	v.string_value = str(a[3])
	return v

# Running threads blocked in a wait: enough to restart each from the start of
# its wait block (script, wait block offset, function, tag, stack; variables too).
func get_persist_threads() -> Array:
	var out := []
	for thread: SheepThread in _threads.values():
		if not (thread.running and thread.blocked) or thread.instance == null or thread.instance.sheep_script == null:
			continue
		var script := thread.instance.sheep_script
		out.append({
			"script_name": script.script_name, "source_text": script.source_text,
			"code_offset": thread.wait_block_code_offset, "function_name": thread.function_name, "tag": thread.tag,
			"stack": thread.stack.map(func(v: SheepValue) -> Array: return _value_to_array(v)),
			"variables": thread.instance.variables.map(func(v: SheepValue) -> Array: return _value_to_array(v)),
		})
	return out

# Recreates saved threads and continues them (they re-enter their wait block).
# `script_loader(script_name, source_text) -> SheepScript`.
func restore_threads(states: Array, script_loader: Callable) -> int:
	var restored := 0
	for state: Dictionary in states:
		var script: SheepScript = script_loader.call(str(state.get("script_name", "")), str(state.get("source_text", "")))
		if script == null:
			push_warning("SheepVM: can't restore thread %s:%s (script not found)" % [state.get("script_name", ""), state.get("function_name", "")])
			continue
		var instance := _get_instance(script)
		var saved_vars: Array = state.get("variables", [])
		if saved_vars.size() == instance.variables.size():
			for i in saved_vars.size():
				instance.variables[i] = _value_from_array(saved_vars[i])
		var thread := _create_thread(instance, int(state.get("code_offset", 0)), str(state.get("function_name", "")), Callable(), str(state.get("tag", "")))
		for a: Array in state.get("stack", []):
			thread.stack.append(_value_from_array(a))
		_continue_execution(thread)
		restored += 1
	return restored

func _get_instance(script: SheepScript) -> SheepInstance:
	if script == null:
		return null
	# Share the live instance so functions in one script see the same variables.
	for instance in _instances:
		if instance.sheep_script == script and instance.reference_count > 0:
			return instance
	var context: SheepInstance = null
	for instance in _instances:
		if instance.reference_count == 0:
			context = instance
			break
	if context == null:
		context = SheepInstance.new()
		_instances.append(context)
	context.sheep_script = script
	# Fresh variables with the script's initial values.
	context.variables.clear()
	for v: Dictionary in script.variables:
		var sv := SheepValue.new()
		sv.type = int(v.get("type", VAL_INT))
		sv.int_value = int(v.get("int_value", 0))
		sv.float_value = float(v.get("float_value", 0.0))
		sv.string_value = String(v.get("string_value", ""))
		context.variables.append(sv)
	return context

func _get_notify_link() -> NotifyLink:
	for link in _notify_links:
		if link.thread == null and link.notified:
			return link
	var link := NotifyLink.new()
	link.vm = weakref(self)
	_notify_links.append(link)
	return link

func _create_thread(instance: SheepInstance, offset: int, function_name: String, finish_callback: Callable, tag: String) -> SheepThread:
	var thread := SheepThread.new()
	thread.id = _next_thread_id
	_next_thread_id += 1
	thread.instance = instance
	thread.code_offset = offset
	thread.function_name = function_name
	thread.function_start_offset = offset
	thread.finish_callback = finish_callback
	thread.tag = tag
	instance.reference_count += 1
	_threads[thread.id] = thread
	return thread

func _start_execution(instance: SheepInstance, offset: int, function_name: String, finish_callback: Callable, tag: String) -> SheepThread:
	if instance == null:
		_call_if_valid(finish_callback)
		return null
	var thread := _create_thread(instance, offset, function_name, finish_callback, tag)
	_continue_execution(thread)
	return thread

func _remove_wait(thread: SheepThread) -> void:
	if thread.wait_counter <= 0:
		push_warning("SheepVM: wait counter underflow on %s" % thread.get_name())
		return
	thread.wait_counter -= 1
	if thread.blocked and thread.wait_counter == 0 and thread.running:
		_continue_execution(thread)

# Releases a finished or stopped thread exactly once: drops the instance
# reference, detaches pending notify links, and fires the finish callback.
func _release_thread(thread: SheepThread) -> void:
	if thread.released:
		return
	thread.released = true
	thread.running = false
	if thread.instance != null:
		thread.instance.reference_count -= 1
	for link in _notify_links:
		if link.thread == thread:
			link.thread = null
	_yielded.erase(thread)
	_threads.erase(thread.id)
	thread_finished.emit(thread.id, thread.get_name())
	var callback := thread.finish_callback
	thread.finish_callback = Callable()
	_call_if_valid(callback)

func _continue_execution(thread: SheepThread) -> void:
	var prev_thread := current_thread
	current_thread = thread

	if not thread.running:
		thread.running = true
		thread_started.emit(thread.id, thread.get_name())
	elif thread.in_wait_block and thread.blocked:
		# Released from a wait block.
		thread.blocked = false
		thread.in_wait_block = false

	var script := thread.instance.sheep_script
	var code := script.bytecode
	var size := code.size()
	var vars := thread.instance.variables
	var pc := thread.code_offset
	var reached_end := false
	var budget := max_instructions_per_run

	while true:
		if pc >= size:
			reached_end = true
			break
		budget -= 1
		if budget < 0:
			push_error("SheepVM: %s exceeded %d instructions without yielding; stopping (infinite loop?)" % [thread.get_name(), max_instructions_per_run])
			thread.running = false
			break
		var op := code[pc]
		var op_pc := pc
		pc += 1
		var operand := 0
		if OPS_WITH_OPERAND.has(op):
			if pc + 4 > size:
				reached_end = true
				break
			operand = code.decode_s32(pc)
			pc += 4
		if trace:
			print("SHEEP %s @%d %s" % [thread.get_name(), op_pc, _format_instruction(script, op, operand)])

		var stop_reading := false
		match op:
			Op.SITN_SPIN:
				pass
			Op.INTERNAL_ERROR:
				_fail_thread(thread, "internal fatal error")
			Op.YIELD:
				thread.yielded = true
				_yielded.append(thread)
				stop_reading = true
			Op.CALL_SYS_V, Op.CALL_SYS_I, Op.CALL_SYS_F, Op.CALL_SYS_S:
				var sys_import := script.get_sys_import(operand)
				if sys_import.is_empty():
					push_error("SheepVM: invalid sysfunc index %d in %s" % [operand, thread.get_name()])
				else:
					# Save pc first: the call may re-enter the VM.
					thread.code_offset = pc
					var result: Variant = _call_sys_func(thread, sys_import)
					match op:
						# Void calls still push a value; the compiler emits a Pop after.
						Op.CALL_SYS_V: _push(thread, SheepValue.make_int(0))
						Op.CALL_SYS_I: _push(thread, SheepValue.make_int(_to_int(result)))
						Op.CALL_SYS_F: _push(thread, SheepValue.make_float(_to_float(result)))
						Op.CALL_SYS_S: _push(thread, SheepValue.make_string(_to_str(result)))
			Op.BRANCH, Op.BRANCH_GOTO:
				pc = operand
			Op.BRANCH_IF_ZERO:
				if _pop(thread).int_value == 0:
					pc = operand
			Op.BEGIN_WAIT:
				thread.in_wait_block = true
				thread.wait_block_code_offset = op_pc
			Op.END_WAIT:
				if thread.wait_counter > 0:
					thread.blocked = true
					stop_reading = true
				else:
					thread.in_wait_block = false
			Op.RETURN_V:
				thread.running = false
				stop_reading = true
			Op.STORE_I, Op.STORE_F, Op.STORE_S:
				var value := _pop(thread)
				if operand >= 0 and operand < vars.size():
					var target := vars[operand]
					match op:
						Op.STORE_I: target.int_value = value.int_value
						Op.STORE_F: target.float_value = value.float_value
						Op.STORE_S: target.string_value = value.string_value
			Op.LOAD_I, Op.LOAD_F, Op.LOAD_S:
				if operand >= 0 and operand < vars.size():
					var source := vars[operand]
					match op:
						Op.LOAD_I: _push(thread, SheepValue.make_int(source.int_value))
						Op.LOAD_F: _push(thread, SheepValue.make_float(source.float_value))
						Op.LOAD_S: _push(thread, SheepValue.make_string(source.string_value))
			Op.PUSH_I:
				_push(thread, SheepValue.make_int(operand))
			Op.PUSH_F:
				_push(thread, SheepValue.make_float(code.decode_float(pc - 4)))
			Op.PUSH_S:
				# A string-typed value holding a constant offset; GetString resolves it.
				var sv := SheepValue.make_string(script.get_string_const(operand))
				sv.int_value = operand
				_push(thread, sv)
			Op.GET_STRING:
				var offset_value := _pop(thread)
				if script.string_consts.has(offset_value.int_value):
					var sv := SheepValue.make_string(script.get_string_const(offset_value.int_value))
					sv.int_value = offset_value.int_value
					_push(thread, sv)
			Op.POP:
				_pop(thread)
			Op.ADD_I, Op.SUB_I, Op.MUL_I, Op.DIV_I, Op.MOD, Op.AND, Op.OR, Op.EQ_I, Op.NE_I, Op.GT_I, Op.LT_I, Op.GE_I, Op.LE_I:
				var b := _pop(thread).int_value
				var a := _pop(thread).int_value
				if b == 0 and (op == Op.DIV_I or op == Op.MOD):
					_fail_thread(thread, "divide by zero error")
				else:
					_push(thread, SheepValue.make_int(_int_binary(op, a, b)))
			Op.ADD_F, Op.SUB_F, Op.MUL_F, Op.DIV_F:
				var b := _pop(thread).float_value
				var a := _pop(thread).float_value
				if op == Op.DIV_F and b == 0.0:
					_fail_thread(thread, "divide by zero error")
				else:
					_push(thread, SheepValue.make_float(_float_binary(op, a, b)))
			Op.EQ_F, Op.NE_F, Op.GT_F, Op.LT_F, Op.GE_F, Op.LE_F:
				var b := _pop(thread).float_value
				var a := _pop(thread).float_value
				_push(thread, SheepValue.make_int(1 if _float_compare(op, a, b) else 0))
			Op.NEG_I:
				var top := _peek(thread, 0)
				top.int_value = _wrap32(-top.int_value)
			Op.NEG_F:
				var top := _peek(thread, 0)
				top.float_value = -top.float_value
			Op.NOT:
				var top := _peek(thread, 0)
				top.int_value = 1 if top.int_value == 0 else 0
			Op.I_TO_F:
				var v := _peek(thread, operand)
				v.float_value = float(v.int_value)
				v.type = VAL_FLOAT
			Op.F_TO_I:
				var v := _peek(thread, operand)
				v.int_value = int(v.float_value)
				v.type = VAL_INT
			_:
				# FUN_005a1f5b default: result 4, the thread ends with an error.
				_fail_thread(thread, "unknown instruction 0x%02x at %d" % [op, op_pc])

		if stop_reading or not thread.running:
			break

	thread.code_offset = pc
	if reached_end:
		thread.running = false

	if not thread.running:
		_release_thread(thread)
	elif not (thread.blocked or thread.yielded):
		push_warning("SheepVM: %s stopped in an unexpected state" % thread.get_name())

	current_thread = prev_thread

# An execution error: the thread ends (GK3.exe thread state 3).
func _fail_thread(thread: SheepThread, message: String) -> void:
	push_error("SheepVM: %s in %s" % [message, thread.get_name()])
	thread.running = false

func _call_sys_func(thread: SheepThread, sys_import: Dictionary) -> Variant:
	var func_name := String(sys_import.get("name", ""))
	var arg_types: Array = sys_import.get("arg_types", [])
	# Top of stack is the argument count pushed by the compiler.
	var arg_count := _pop(thread).int_value
	if arg_count != arg_types.size():
		push_warning("SheepVM: %s called with %d args, import declares %d" % [func_name, arg_count, arg_types.size()])
	var start := thread.stack.size() - arg_count
	if start < 0 or arg_count < 0:
		push_error("SheepVM: stack underflow calling %s in %s" % [func_name, thread.get_name()])
		thread.stack.clear()
		return 0
	var args := []
	for i in arg_count:
		var sv := thread.stack[start + i]
		var arg_type: int = arg_types[i] if i < arg_types.size() else sv.type
		match arg_type:
			VAL_INT: args.append(sv.get_int())
			VAL_FLOAT: args.append(sv.get_float())
			_: args.append(sv.get_string())
	thread.stack.resize(start)

	var entry: Dictionary = _sys_funcs.get(func_name.to_lower(), {})
	if entry.is_empty():
		# Warn once per name; unimplemented_calls tracks what's still missing.
		if not unimplemented_calls.has(func_name):
			push_warning("SheepVM: unimplemented sysfunc %s(%s) in %s (further calls not logged)" % [func_name, ", ".join(args.map(func(a): return str(a))), thread.get_name()])
		unimplemented_calls[func_name] = int(unimplemented_calls.get(func_name, 0)) + 1
		return "" if int(sys_import.get("return_type", 0)) == VAL_STRING else 0
	var result: Variant = (entry.callable as Callable).callv(args)
	if _execution_error:
		push_error("SheepVM: an error occurred while executing %s" % thread.get_name())
		_execution_error = false
	return result

@warning_ignore("integer_division")
func _int_binary(op: int, a: int, b: int) -> int:
	match op:
		Op.ADD_I: return _wrap32(a + b)
		Op.SUB_I: return _wrap32(a - b)
		Op.MUL_I: return _wrap32(a * b)
		Op.DIV_I:
			return _wrap32(a / b) if b != 0 else 0
		Op.MOD:
			return a % b if b != 0 else 0
		Op.AND: return 1 if (a != 0 and b != 0) else 0
		Op.OR: return 1 if (a != 0 or b != 0) else 0
		Op.EQ_I: return 1 if a == b else 0
		Op.NE_I: return 1 if a != b else 0
		Op.GT_I: return 1 if a > b else 0
		Op.LT_I: return 1 if a < b else 0
		Op.GE_I: return 1 if a >= b else 0
		Op.LE_I: return 1 if a <= b else 0
	return 0

func _float_binary(op: int, a: float, b: float) -> float:
	match op:
		Op.ADD_F: return a + b
		Op.SUB_F: return a - b
		Op.MUL_F: return a * b
		Op.DIV_F:
			return a / b if b != 0.0 else 0.0
	return 0.0

func _float_compare(op: int, a: float, b: float) -> bool:
	match op:
		Op.EQ_F: return a == b   # FUN_005a1f5b: exact
		Op.NE_F: return a != b
		Op.GT_F: return a > b
		Op.LT_F: return a < b
		Op.GE_F: return a >= b
		Op.LE_F: return a <= b
	return false

func _push(thread: SheepThread, value: SheepValue) -> void:
	if thread.stack.size() >= MAX_STACK:
		_stack_overflow(thread)
		return
	thread.stack.push_back(value)

func _pop(thread: SheepThread) -> SheepValue:
	if thread.stack.is_empty():
		push_error("SheepVM: stack underflow in %s" % thread.get_name())
		return SheepValue.make_int(0)
	return thread.stack.pop_back()

func _peek(thread: SheepThread, index: int) -> SheepValue:
	var i := thread.stack.size() - 1 - index
	if i < 0 or index < 0:
		push_error("SheepVM: bad stack peek %d in %s" % [index, thread.get_name()])
		return SheepValue.make_int(0)
	return thread.stack[i]

func _stack_overflow(thread: SheepThread) -> void:
	push_error("SheepVM: stack overflow in %s; stopping thread" % thread.get_name())
	thread.running = false

static func _wrap32(v: int) -> int:
	v = v & 0xFFFFFFFF
	return v - 0x100000000 if v >= 0x80000000 else v

static func _to_int(v: Variant) -> int:
	match typeof(v):
		TYPE_BOOL, TYPE_INT, TYPE_FLOAT: return int(v)
		TYPE_STRING, TYPE_STRING_NAME: return String(v).to_int()
	return 0

static func _to_float(v: Variant) -> float:
	match typeof(v):
		TYPE_BOOL, TYPE_INT, TYPE_FLOAT: return float(v)
		TYPE_STRING, TYPE_STRING_NAME: return String(v).to_float()
	return 0.0

static func _to_str(v: Variant) -> String:
	return "" if v == null else str(v)

static func _call_if_valid(callback: Callable) -> void:
	if callback.is_valid():
		callback.call()


# ---- Disassembly ----

# Returns one line per instruction, e.g. "0012  CallSysFunctionV  SetFlag".
# Function entry points are labelled. Unknown opcodes and truncated operands are
# reported inline, so this doubles as a validator for real scripts.
static func disassemble(script: SheepScript) -> PackedStringArray:
	var lines := PackedStringArray()
	var entries := {}
	for fname: String in script.functions:
		entries[int(script.functions[fname])] = fname
	var code := script.bytecode
	var pc := 0
	while pc < code.size():
		if entries.has(pc):
			lines.append("%s:" % entries[pc])
		var op := code[pc]
		var operand := 0
		var start := pc
		pc += 1
		if OPS_WITH_OPERAND.has(op):
			if pc + 4 > code.size():
				lines.append("%04d  <truncated operand for 0x%02x>" % [start, op])
				break
			operand = code.decode_s32(pc)
			pc += 4
		lines.append("%04d  %s" % [start, _format_instruction(script, op, operand)])
	return lines

static func op_name(op: int) -> String:
	var key: Variant = Op.find_key(op)
	return String(key).to_pascal_case() if key != null else "Unknown_0x%02x" % op

static func _format_instruction(script: SheepScript, op: int, operand: int) -> String:
	var name := op_name(op)
	match op:
		Op.CALL_SYS_V, Op.CALL_SYS_I, Op.CALL_SYS_F, Op.CALL_SYS_S:
			var sys_import := script.get_sys_import(operand)
			return "%s %s" % [name, sys_import.get("name", "<bad index %d>" % operand)]
		Op.PUSH_S:
			return "%s %d \"%s\"" % [name, operand, script.get_string_const(operand).c_escape()]
		Op.PUSH_F:
			var bytes := PackedByteArray()
			bytes.resize(4)
			bytes.encode_s32(0, operand)
			return "%s %s" % [name, bytes.decode_float(0)]
		Op.STORE_I, Op.STORE_F, Op.STORE_S, Op.LOAD_I, Op.LOAD_F, Op.LOAD_S:
			var var_name := ""
			if operand >= 0 and operand < script.variables.size():
				var_name = " (%s)" % script.variables[operand].get("name", "")
			return "%s %d%s" % [name, operand, var_name]
	if OPS_WITH_OPERAND.has(op):
		return "%s %d" % [name, operand]
	return name
