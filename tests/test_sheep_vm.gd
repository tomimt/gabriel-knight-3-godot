extends SceneTree

# Standalone checks for scripts/sheep_vm.gd using hand-assembled bytecode.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_vm.gd

const Op := SheepVM.Op

var _failures := 0
var _checks := 0

var vm: SheepVM
var captured: Array = []
var pending_waits: Array[Callable] = []

func _init() -> void:
	_run()
	print("sheep_vm tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)


# ---- Assembly helpers ----

# Sysimport table shared by every test script (index = position).
const IMPORTS := [
	["Capture", 0, [1]],        # 0: void Capture(int)
	["CaptureF", 0, [2]],       # 1: void CaptureF(float)
	["CaptureS", 0, [3]],       # 2: void CaptureS(string)
	["Delay", 0, []],           # 3: void Delay()  (waitable)
	["GetSeven", 1, []],        # 4: int GetSeven()
	["Missing", 0, [1]],        # 5: void Missing(int) — never registered
	["RunSheep", 0, [3, 3]],    # 6: void RunSheep(string script, string func) (waitable)
	["Half", 2, [2]],           # 7: float Half(float)
	["Greet", 3, [3]],          # 8: string Greet(string)
]

class Asm:
	var code := PackedByteArray()
	var labels := {}
	var fixups := []   # [code position, label]

	func op(o: int) -> Asm:
		code.append(o)
		return self

	func op_i(o: int, v: int) -> Asm:
		code.append(o)
		var at := code.size()
		code.resize(at + 4)
		code.encode_s32(at, v)
		return self

	func op_f(o: int, v: float) -> Asm:
		code.append(o)
		var at := code.size()
		code.resize(at + 4)
		code.encode_float(at, v)
		return self

	func jump(o: int, label: String) -> Asm:
		code.append(o)
		fixups.append([code.size(), label])
		code.resize(code.size() + 4)
		return self

	func label(name: String) -> Asm:
		labels[name] = code.size()
		return self

	# Push args, then arg count, then call; void calls are followed by Pop.
	func call_v(index: int, argc: int) -> Asm:
		op_i(SheepVM.Op.PUSH_I, argc)
		op_i(SheepVM.Op.CALL_SYS_V, index)
		return op(SheepVM.Op.POP)

	func finish() -> PackedByteArray:
		for f in fixups:
			code.encode_s32(f[0], labels[f[1]])
		return code

func make_script(name: String, code: PackedByteArray, funcs := {"main$": 0}, strings := {}, vars := []) -> SheepScript:
	var s := SheepScript.new()
	s.script_name = name
	s.bytecode = code
	s.functions = funcs
	s.string_consts = strings
	s.variables = vars
	for imp in IMPORTS:
		s.sys_imports.append({"name": imp[0], "return_type": imp[1], "arg_types": imp[2]})
	return s

func int_var(name: String, value := 0) -> Dictionary:
	return {"name": name, "type": 1, "int_value": value, "float_value": 0.0, "string_value": ""}

func float_var(name: String, value := 0.0) -> Dictionary:
	return {"name": name, "type": 2, "int_value": 0, "float_value": value, "string_value": ""}

func string_var(name: String) -> Dictionary:
	return {"name": name, "type": 3, "int_value": 0, "float_value": 0.0, "string_value": ""}


# ---- Fixture ----

var scripts := {}

func _new_vm() -> void:
	vm = SheepVM.new()
	captured.clear()
	pending_waits.clear()
	scripts.clear()
	vm.register_sys_func("Capture", func(v: int): captured.append(v))
	vm.register_sys_func("CaptureF", func(v: float): captured.append(v))
	vm.register_sys_func("CaptureS", func(v: String): captured.append(v))
	vm.register_sys_func("Delay", _sys_delay, true)
	vm.register_sys_func("GetSeven", func(): return 7)
	vm.register_sys_func("Half", func(v: float): return v / 2.0)
	vm.register_sys_func("Greet", func(v: String): return "hi " + v)
	vm.register_sys_func("RunSheep", _sys_run_sheep, true)

# Waitable stand-in for e.g. a timer: completes when the test calls the Callable.
func _sys_delay() -> void:
	var done := vm.add_wait()
	if done.is_valid():
		pending_waits.append(done)

# Stand-in for CallSheep: child inherits the tag and notifies the caller's wait.
func _sys_run_sheep(script_name: String, func_name: String) -> void:
	vm.execute(scripts.get(script_name), func_name, vm.add_wait(), vm.get_current_tag())


# ---- Tests ----

func _run() -> void:
	_test_int_arithmetic()
	_test_float_arithmetic()
	_test_comparisons_and_logic()
	_test_strings_and_variables()
	_test_sysfunc_returns()
	_test_branching()
	_test_wait_block()
	_test_wait_without_waits()
	_test_stop_execution()
	_test_nested_call_shares_instance()
	_test_evaluate()
	_test_function_resolution()
	_test_yield()
	_test_undeclared_sysfunc()
	_test_finish_callback_on_bad_function()
	_test_instruction_budget()
	_test_disassemble()

func _test_instruction_budget() -> void:
	_new_vm()
	vm.max_instructions_per_run = 1000
	var fired := [false]
	var a := Asm.new()
	a.label("spin").jump(Op.BRANCH, "spin")
	var id := vm.execute(make_script("spin", a.finish()), "main$", func(): fired[0] = true)
	_check(not vm.is_thread_running(id) and fired[0], "infinite loop stopped by instruction budget")

func _test_int_arithmetic() -> void:
	_new_vm()
	var a := Asm.new()
	# (2 + 3) * 4 - 6 = 14 ; 14 / 4 = 3 ; 14 % 4 = 2 ; -(5) ; 7 / 0 = 0
	a.op_i(Op.PUSH_I, 2).op_i(Op.PUSH_I, 3).op(Op.ADD_I).op_i(Op.PUSH_I, 4).op(Op.MUL_I).op_i(Op.PUSH_I, 6).op(Op.SUB_I)
	a.call_v(0, 1)
	a.op_i(Op.PUSH_I, 14).op_i(Op.PUSH_I, 4).op(Op.DIV_I).call_v(0, 1)
	a.op_i(Op.PUSH_I, 14).op_i(Op.PUSH_I, 4).op(Op.MOD).call_v(0, 1)
	a.op_i(Op.PUSH_I, 5).op(Op.NEG_I).call_v(0, 1)
	a.op_i(Op.PUSH_I, -7).op_i(Op.PUSH_I, 2).op(Op.DIV_I).call_v(0, 1)
	a.op_i(Op.PUSH_I, 2147483647).op_i(Op.PUSH_I, 1).op(Op.ADD_I).call_v(0, 1)
	a.op(Op.RETURN_V)
	var id := vm.execute(make_script("arith", a.finish()), "main$")
	_check(id > 0, "int arithmetic: thread id assigned")
	_check(captured == [14, 3, 2, -5, -3, -2147483648], "int arithmetic results (got %s)" % [captured])
	_check(not vm.is_thread_running(id), "int arithmetic: thread finished")

func _test_float_arithmetic() -> void:
	_new_vm()
	var a := Asm.new()
	a.op_f(Op.PUSH_F, 1.5).op_f(Op.PUSH_F, 2.0).op(Op.MUL_F).call_v(1, 1)          # 3.0
	a.op_f(Op.PUSH_F, 1.0).op_f(Op.PUSH_F, 4.0).op(Op.DIV_F).call_v(1, 1)          # 0.25
	a.op_f(Op.PUSH_F, 2.5).op(Op.NEG_F).call_v(1, 1)                               # -2.5
	# IToF on the deeper of two stack entries: 3 + 0.5 = 3.5
	a.op_i(Op.PUSH_I, 3).op_f(Op.PUSH_F, 0.5).op_i(Op.I_TO_F, 1).op(Op.ADD_F).call_v(1, 1)
	# FToI truncates: 7.9 -> 7
	a.op_f(Op.PUSH_F, 7.9).op_i(Op.F_TO_I, 0).call_v(0, 1)
	a.op(Op.RETURN_V)
	vm.execute(make_script("floats", a.finish()), "main$")
	_check(captured.size() == 5, "float arithmetic: 5 results (got %d)" % captured.size())
	if captured.size() == 5:
		_check(is_equal_approx(captured[0], 3.0), "float mul")
		_check(is_equal_approx(captured[1], 0.25), "float div")
		_check(is_equal_approx(captured[2], -2.5), "float negate")
		_check(is_equal_approx(captured[3], 3.5), "IToF converts value below top")
		_check(captured[4] == 7, "FToI truncates")
	_test_execution_errors()

# GK3.exe FUN_005a1f5b: divide by zero, 0x0C and unknown opcodes end the thread;
# float == compares exactly.
func _test_execution_errors() -> void:
	var cases := [
		["int div0", func(a: Asm) -> void: a.op_i(Op.PUSH_I, 1).op_i(Op.PUSH_I, 0).op(Op.DIV_I)],
		["mod0", func(a: Asm) -> void: a.op_i(Op.PUSH_I, 1).op_i(Op.PUSH_I, 0).op(Op.MOD)],
		["float div0", func(a: Asm) -> void: a.op_f(Op.PUSH_F, 1.0).op_f(Op.PUSH_F, 0.0).op(Op.DIV_F)],
		["0x0C", func(a: Asm) -> void: a.op(Op.INTERNAL_ERROR)],
		["breakpoint 0x34", func(a: Asm) -> void: a.op(Op.DEBUG_BREAKPOINT)],
	]
	for c: Array in cases:
		_new_vm()
		var a := Asm.new()
		(c[1] as Callable).call(a)
		a.op_i(Op.PUSH_I, 99).call_v(0, 1).op(Op.RETURN_V)
		var finished := [false]
		var id := vm.execute(make_script("err", a.finish()), "main$", func() -> void: finished[0] = true)
		_check(captured.is_empty() and not vm.is_thread_running(id), "%s ends the thread (got %s)" % [c[0], captured])
		_check(finished[0], "%s: finish callback still runs" % c[0])
	_new_vm()
	var a := Asm.new()
	a.op_f(Op.PUSH_F, 0.1).op_f(Op.PUSH_F, 0.1000001).op(Op.EQ_F).call_v(0, 1).op(Op.RETURN_V)
	vm.execute(make_script("feq", a.finish()), "main$")
	_check(captured == [0], "float == is exact (got %s)" % [captured])

func _test_comparisons_and_logic() -> void:
	_new_vm()
	var a := Asm.new()
	var int_cases := [[Op.EQ_I, 3, 3], [Op.NE_I, 3, 3], [Op.GT_I, 4, 3], [Op.LT_I, 4, 3], [Op.GE_I, 3, 3], [Op.LE_I, 4, 3], [Op.AND, 1, 0], [Op.OR, 1, 0]]
	for c in int_cases:
		a.op_i(Op.PUSH_I, c[1]).op_i(Op.PUSH_I, c[2]).op(c[0]).call_v(0, 1)
	var float_cases := [[Op.EQ_F, 0.1, 0.1000001], [Op.NE_F, 0.1, 0.2], [Op.GT_F, 0.5, 1.0], [Op.LE_F, 1.0, 1.0]]
	for c in float_cases:
		a.op_f(Op.PUSH_F, c[1]).op_f(Op.PUSH_F, c[2]).op(c[0]).call_v(0, 1)
	a.op_i(Op.PUSH_I, 0).op(Op.NOT).call_v(0, 1)
	a.op_i(Op.PUSH_I, 9).op(Op.NOT).call_v(0, 1)
	a.op(Op.RETURN_V)
	vm.execute(make_script("cmp", a.finish()), "main$")
	# EQ_F is exact in GK3.exe (FUN_005a1f5b): 0.1 != 0.1000001.
	_check(captured == [1, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1, 1, 0], "comparisons/logic (got %s)" % [captured])

func _test_strings_and_variables() -> void:
	_new_vm()
	var a := Asm.new()
	# s = "abc"; CaptureS(s); i = 41 + 1; CaptureI(i); f = 1.25; CaptureF(f)
	a.op_i(Op.PUSH_S, 0).op(Op.GET_STRING).op_i(Op.STORE_S, 2)
	a.op_i(Op.LOAD_S, 2).call_v(2, 1)
	a.op_i(Op.PUSH_I, 41).op_i(Op.PUSH_I, 1).op(Op.ADD_I).op_i(Op.STORE_I, 0)
	a.op_i(Op.LOAD_I, 0).call_v(0, 1)
	a.op_f(Op.PUSH_F, 1.25).op_i(Op.STORE_F, 1)
	a.op_i(Op.LOAD_F, 1).call_v(1, 1)
	# Literal string directly as an argument, and an int coerced to a string arg.
	a.op_i(Op.PUSH_S, 4).op(Op.GET_STRING).call_v(2, 1)
	a.op_i(Op.PUSH_I, 12).call_v(2, 1)
	a.op(Op.RETURN_V)
	var s := make_script("strs", a.finish(), {"main$": 0}, {0: "abc", 4: "Gabriel"}, [int_var("i", 5), float_var("f"), string_var("s")])
	vm.execute(s, "main$")
	_check(captured == ["abc", 42, 1.25, "Gabriel", "12"], "strings/variables (got %s)" % [captured])
	# A new execution gets fresh variables (initial value 5, not 42).
	captured.clear()
	var b := Asm.new()
	b.op_i(Op.LOAD_I, 0).call_v(0, 1).op(Op.RETURN_V)
	s.bytecode = b.finish()
	vm.execute(s, "main$")
	_check(captured == [5], "variables reset between executions (got %s)" % [captured])

func _test_sysfunc_returns() -> void:
	_new_vm()
	var a := Asm.new()
	a.op_i(Op.PUSH_I, 0).op_i(Op.CALL_SYS_I, 4).call_v(0, 1)                                       # GetSeven
	a.op_f(Op.PUSH_F, 5.0).op_i(Op.PUSH_I, 1).op_i(Op.CALL_SYS_F, 7).call_v(1, 1)                  # Half(5.0)
	a.op_i(Op.PUSH_I, 3).op_i(Op.PUSH_I, 1).op_i(Op.CALL_SYS_F, 7).call_v(1, 1)                    # Half(int 3) coerced
	a.op_i(Op.PUSH_S, 0).op(Op.GET_STRING).op_i(Op.PUSH_I, 1).op_i(Op.CALL_SYS_S, 8).call_v(2, 1)  # Greet("Grace")
	a.op(Op.RETURN_V)
	vm.execute(make_script("rets", a.finish(), {"main$": 0}, {0: "Grace"}), "main$")
	_check(captured == [7, 2.5, 1.5, "hi Grace"], "sysfunc return values (got %s)" % [captured])

func _test_branching() -> void:
	_new_vm()
	var a := Asm.new()
	# for (i = 0; i < 3; i++) Capture(i); if (0) Capture(100) else Capture(200)
	a.op_i(Op.PUSH_I, 0).op_i(Op.STORE_I, 0)
	a.label("loop")
	a.op_i(Op.LOAD_I, 0).op_i(Op.PUSH_I, 3).op(Op.LT_I).jump(Op.BRANCH_IF_ZERO, "done")
	a.op_i(Op.LOAD_I, 0).call_v(0, 1)
	a.op_i(Op.LOAD_I, 0).op_i(Op.PUSH_I, 1).op(Op.ADD_I).op_i(Op.STORE_I, 0)
	a.jump(Op.BRANCH, "loop")
	a.label("done")
	a.op_i(Op.PUSH_I, 0).jump(Op.BRANCH_IF_ZERO, "else")
	a.op_i(Op.PUSH_I, 100).call_v(0, 1).jump(Op.BRANCH_GOTO, "end")
	a.label("else")
	a.op_i(Op.PUSH_I, 200).call_v(0, 1)
	a.label("end")
	a.op(Op.RETURN_V)
	vm.execute(make_script("branch", a.finish(), {"main$": 0}, {}, [int_var("i")]), "main$")
	_check(captured == [0, 1, 2, 200], "loop + if/else (got %s)" % [captured])

func _wait_script() -> SheepScript:
	var a := Asm.new()
	a.op_i(Op.PUSH_I, 1).call_v(0, 1)
	a.op(Op.BEGIN_WAIT).call_v(3, 0).call_v(3, 0).op(Op.END_WAIT)
	a.op_i(Op.PUSH_I, 2).call_v(0, 1)
	a.op(Op.RETURN_V)
	return make_script("waiter", a.finish())

func _test_wait_block() -> void:
	_new_vm()
	var finished := [false]
	var id := vm.execute(_wait_script(), "main$", func(): finished[0] = true)
	_check(captured == [1], "wait: runs up to EndWait (got %s)" % [captured])
	_check(pending_waits.size() == 2, "wait: two waits registered")
	_check(vm.is_thread_running(id), "wait: thread still running while blocked")
	_check(not finished[0], "wait: finish callback not fired yet")
	pending_waits[0].call()
	_check(captured == [1], "wait: still blocked after first completion")
	pending_waits[0].call()  # duplicate notify must be ignored
	_check(captured == [1], "wait: duplicate notify ignored")
	pending_waits[1].call()
	_check(captured == [1, 2], "wait: resumes after last completion (got %s)" % [captured])
	_check(not vm.is_thread_running(id) and finished[0], "wait: thread finished, callback fired")

func _test_wait_without_waits() -> void:
	_new_vm()
	# Waitable call outside a wait block: add_wait() returns an invalid Callable, no blocking.
	var a := Asm.new()
	a.call_v(3, 0).op_i(Op.PUSH_I, 5).call_v(0, 1).op(Op.RETURN_V)
	vm.execute(make_script("nowait", a.finish()), "main$")
	_check(pending_waits.is_empty() and captured == [5], "waitable outside wait block doesn't block")

func _test_stop_execution() -> void:
	_new_vm()
	var finished := [0]
	var id := vm.execute(_wait_script(), "main$", func(): finished[0] += 1, "SceneLayer")
	_check(vm.is_thread_running(id), "stop: blocked thread running")
	vm.stop_execution("scenelayer")  # case-insensitive tag match
	_check(not vm.is_thread_running(id), "stop: thread stopped")
	_check(finished[0] == 1, "stop: finish callback fired once")
	for done in pending_waits:
		done.call()
	_check(captured == [1], "stop: late completions don't resume the thread")
	_check(not vm.is_any_thread_running(), "stop: no threads running")

func _test_nested_call_shares_instance() -> void:
	_new_vm()
	# main$: v = 10; wait RunSheep("shared", "child"); Capture(v)
	# child$: Capture(v); v = v + 1; wait Delay(); ReturnV
	var a := Asm.new()
	a.op_i(Op.PUSH_I, 10).op_i(Op.STORE_I, 0)
	a.op(Op.BEGIN_WAIT)
	a.op_i(Op.PUSH_S, 0).op(Op.GET_STRING).op_i(Op.PUSH_S, 7).op(Op.GET_STRING).call_v(6, 2)
	a.op(Op.END_WAIT)
	a.op_i(Op.LOAD_I, 0).call_v(0, 1)
	a.op(Op.RETURN_V)
	var child_offset := a.code.size()
	a.op_i(Op.LOAD_I, 0).call_v(0, 1)
	a.op_i(Op.LOAD_I, 0).op_i(Op.PUSH_I, 1).op(Op.ADD_I).op_i(Op.STORE_I, 0)
	a.op(Op.BEGIN_WAIT).call_v(3, 0).op(Op.END_WAIT)
	a.op(Op.RETURN_V)
	var s := make_script("shared", a.finish(), {"main$": 0, "child$": child_offset}, {0: "shared", 7: "child"}, [int_var("v")])
	scripts["shared"] = s
	var tags := []
	vm.thread_started.connect(func(_id, _n): tags.append(vm.get_current_tag()))
	var id := vm.execute(s, "main$", Callable(), "Cutscene")
	_check(captured == [10], "nested: child sees parent's variable (got %s)" % [captured])
	_check(tags == ["Cutscene", "Cutscene"], "nested: child inherits tag (got %s)" % [tags])
	_check(vm.is_thread_running(id) and pending_waits.size() == 1, "nested: parent blocked on child")
	pending_waits[0].call()
	_check(captured == [10, 11], "nested: parent resumes after child, sees child's write (got %s)" % [captured])
	_check(not vm.is_any_thread_running(), "nested: all threads finished")

func _test_evaluate() -> void:
	_new_vm()
	var a := Asm.new()
	# $n == 5 && $v == 2
	a.op_i(Op.LOAD_I, 0).op_i(Op.PUSH_I, 5).op(Op.EQ_I)
	a.op_i(Op.LOAD_I, 1).op_i(Op.PUSH_I, 2).op(Op.EQ_I).op(Op.AND)
	a.op(Op.RETURN_V)
	var s := make_script("nvc", a.finish(), {"X$": 0}, {}, [int_var("n"), int_var("v")])
	_check(vm.evaluate(s, 5, 2), "evaluate: true condition")
	_check(not vm.evaluate(s, 4, 2), "evaluate: false condition")
	var empty := Asm.new()
	empty.op(Op.RETURN_V)
	_check(not vm.evaluate(make_script("empty", empty.finish(), {"X$": 0})), "evaluate: empty stack is false")

func _test_function_resolution() -> void:
	_new_vm()
	var a := Asm.new()
	a.op_i(Op.PUSH_I, 1).call_v(0, 1).op(Op.RETURN_V)
	var second := a.code.size()
	a.op_i(Op.PUSH_I, 2).call_v(0, 1).op(Op.RETURN_V)
	var s := make_script("funcs", a.finish(), {"First$": 0, "Second$": second})
	vm.execute(s, "Second")      # '$' appended
	vm.execute(s, "first$")      # case-insensitive
	vm.execute(s)                # offset 0
	_check(captured == [2, 1, 1], "function name resolution (got %s)" % [captured])
	# Running off the end of the bytecode without ReturnV finishes the thread.
	var b := Asm.new()
	b.op_i(Op.PUSH_I, 3).call_v(0, 1)
	var id := vm.execute(make_script("noret", b.finish()), "main$")
	_check(captured.back() == 3 and not vm.is_thread_running(id), "end of bytecode finishes thread")

func _test_yield() -> void:
	_new_vm()
	var a := Asm.new()
	a.op_i(Op.PUSH_I, 1).call_v(0, 1).op(Op.YIELD).op_i(Op.PUSH_I, 2).call_v(0, 1).op(Op.RETURN_V)
	var id := vm.execute(make_script("yield", a.finish()), "main$")
	_check(captured == [1] and vm.is_thread_running(id), "yield: suspends after Yield")
	vm.tick()
	_check(captured == [1, 2] and not vm.is_thread_running(id), "yield: tick resumes (got %s)" % [captured])

func _test_undeclared_sysfunc() -> void:
	_new_vm()
	var a := Asm.new()
	# Missing(99) is unregistered; its args must still be popped.
	a.op_i(Op.PUSH_I, 99).call_v(5, 1)
	a.op_i(Op.PUSH_I, 4).call_v(0, 1)
	a.op(Op.RETURN_V)
	vm.execute(make_script("missing", a.finish()), "main$")
	_check(captured == [4], "undeclared sysfunc pops its args (got %s)" % [captured])
	_check(vm.unimplemented_calls == {"Missing": 1}, "unimplemented call counted (got %s)" % [vm.unimplemented_calls])

func _test_finish_callback_on_bad_function() -> void:
	_new_vm()
	var fired := [false]
	var a := Asm.new()
	a.op(Op.RETURN_V)
	var id := vm.execute(make_script("bad", a.finish()), "nope", func(): fired[0] = true)
	_check(id == 0 and fired[0], "missing function: returns 0, finish callback fires")
	fired[0] = false
	vm.execute(null, "main$", func(): fired[0] = true)
	_check(fired[0], "null script: finish callback fires")

func _test_disassemble() -> void:
	var a := Asm.new()
	a.op_i(Op.PUSH_S, 0).op(Op.GET_STRING).call_v(2, 1).op(Op.RETURN_V)
	var s := make_script("dis", a.finish(), {"main$": 0}, {0: "hello"})
	var lines := SheepVM.disassemble(s)
	var text := "\n".join(lines)
	_check(lines[0] == "main$:", "disassemble: function label")
	_check(text.contains("PushS 0 \"hello\""), "disassemble: string constant")
	_check(text.contains("CallSysV CaptureS"), "disassemble: sysfunc name")
	_check(lines[lines.size() - 1].ends_with("ReturnV"), "disassemble: ends with ReturnV")
