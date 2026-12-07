extends SceneTree

# Standalone checks for scripts/sheep_compiler.gd: compile Sheep source, check
# bytecode against the original compiler's conventions, and run it on SheepVM.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_compiler.gd

const Op := SheepVM.Op

var _failures := 0
var _checks := 0
var captured: Array = []
var flags := {}
var pending: Array[Callable] = []
var vm: SheepVM

const SIGS := {
	"capture": { "name": "Capture", "return_type": 0, "arg_types": [1] },
	"capturef": { "name": "CaptureF", "return_type": 0, "arg_types": [2] },
	"captures": { "name": "CaptureS", "return_type": 0, "arg_types": [3] },
	"getflag": { "name": "GetFlag", "return_type": 1, "arg_types": [3] },
	"setflag": { "name": "SetFlag", "return_type": 0, "arg_types": [3] },
	"iscurrenttime": { "name": "IsCurrentTime", "return_type": 1, "arg_types": [3] },
	"settimerseconds": { "name": "SetTimerSeconds", "return_type": 0, "arg_types": [2] },
	"lookitpoint": { "name": "LookitPoint", "return_type": 0, "arg_types": [3, 2, 2, 2, 3, 2] },
	"getegoname": { "name": "GetEgoName", "return_type": 3, "arg_types": [] },
	"half": { "name": "Half", "return_type": 2, "arg_types": [2] },
}

func _init() -> void:
	_run()
	print("sheep_compiler tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _fresh_vm() -> void:
	vm = SheepVM.new()
	captured.clear()
	flags.clear()
	pending.clear()
	vm.register_sys_func("Capture", func(v: int) -> void: captured.append(v))
	vm.register_sys_func("CaptureF", func(v: float) -> void: captured.append(v))
	vm.register_sys_func("CaptureS", func(v: String) -> void: captured.append(v))
	vm.register_sys_func("GetFlag", func(f: String) -> int: return 1 if flags.get(f.to_lower(), false) else 0)
	vm.register_sys_func("SetFlag", func(f: String) -> void: flags[f.to_lower()] = true)
	vm.register_sys_func("IsCurrentTime", func(t: String) -> int: return 1 if t.to_upper() == "110A" else 0)
	vm.register_sys_func("SetTimerSeconds", _timer, true)
	vm.register_sys_func("GetEgoName", func() -> String: return "Gabriel")
	vm.register_sys_func("Half", func(v: float) -> float: return v / 2.0)

func _timer(_seconds: float) -> void:
	var done := vm.add_wait()
	if done.is_valid():
		pending.append(done)

func _compile(src: String) -> SheepScript:
	var c := SheepCompiler.new(SIGS)
	var s := c.compile(src, "TEST")
	if s == null:
		push_error("compile failed: %s" % "; ".join(c.errors))
	return s

func _run_src(src: String) -> Array:
	_fresh_vm()
	var s := _compile(src)
	if s != null:
		vm.execute(s)
	return captured

func _ops(s: SheepScript) -> Array:
	var out := []
	var pc := 0
	while pc < s.bytecode.size():
		var op := s.bytecode[pc]
		if SheepVM.OPS_WITH_OPERAND.has(op):
			out.append("%s %d" % [SheepVM.op_name(op), s.bytecode.decode_s32(pc + 1)])
			pc += 5
		else:
			out.append(SheepVM.op_name(op))
			pc += 1
	return out


func _run() -> void:
	_test_arg_conversion_matches_original()
	_test_arithmetic_and_precedence()
	_test_if_else_and_logic()
	_test_variables_and_types()
	_test_goto_loops()
	_test_wait()
	_test_conditions()
	_test_full_script_layout()
	_test_lexing()
	_test_errors()

func _test_arg_conversion_matches_original() -> void:
	# Shipped bytecode: SetTimerSeconds(2) -> PushI 2; IToF 0; PushI 1; CallSysV; Pop
	var s := _compile("{ SetTimerSeconds(2); }")
	_check(_ops(s) == ["PushI 2", "IToF 0", "PushI 1", "CallSysV 0", "Pop"], "SetTimerSeconds(2) bytecode (got %s)" % [_ops(s)])
	# Shipped LookitPoint: IToF 4, 3, 2, 0 (string arg at depth 1 untouched)
	s = _compile("{ LookitPoint(\"a\", 1, 2, 3, \"b\", 4); }")
	var conv := _ops(s).filter(func(o: String) -> bool: return o.begins_with("IToF"))
	_check(conv == ["IToF 4", "IToF 3", "IToF 2", "IToF 0"], "multi-arg conversion order (got %s)" % [conv])
	_check(s.sys_imports[0].name == "LookitPoint" and s.sys_imports[0].arg_types == [3, 2, 2, 2, 3, 2], "import table entry")
	_check(s.string_consts[0] == "", "empty string is constant 0")

func _test_arithmetic_and_precedence() -> void:
	_check(_run_src("{ Capture(2 + 3 * 4); Capture((2 + 3) * 4); Capture(10 - 4 - 3); Capture(17 % 5); Capture(-3 + 1); }") == [14, 20, 3, 2, -2], "int precedence/associativity (got %s)" % [captured])
	_check(_run_src("{ CaptureF(1 + 0.5); CaptureF(0.5 + 1); CaptureF(3 / 2.0); CaptureF(Half(3)); }") == [1.5, 1.5, 1.5, 1.5], "mixed int/float converts the int operand (got %s)" % [captured])
	_check(_run_src("symbols { int a$ = 5; } code { M$() { Capture(a$-1); Capture(-a$); } }") == [4, -5], "binary minus vs negative literal (got %s)" % [captured])

func _test_if_else_and_logic() -> void:
	var src := "symbols { int i$; } code { M$() { i$ = 0; %s } }"
	var chain := "if (i$ == 1) { Capture(1); } else if (i$ == 0) { Capture(0); } else { Capture(9); }"
	_check(_run_src(src % chain) == [0], "else-if chain picks middle branch")
	_check(_run_src(src % "if (i$) { Capture(1); } else { Capture(2); } if (!i$) { Capture(3); }") == [2, 3], "if/else + not")
	_check(_run_src("{ Capture(1 && 0); Capture(1 || 0); Capture(3 > 2 && 2 >= 2); Capture(1 != 1); Capture(!0 == 1); }") == [0, 1, 1, 0, 1], "logic and comparisons (got %s)" % [captured])

func _test_variables_and_types() -> void:
	var src := "symbols { int i$ = 3; float f$ = 1.5; string s$ = \"hi\"; } code { M$() { f$ = i$; i$ = 2.75; s$ = GetEgoName(); CaptureF(f$); Capture(i$); CaptureS(s$); } }"
	_check(_run_src(src) == [3.0, 2, "Gabriel"], "stores convert int<->float, string vars (got %s)" % [captured])
	var s := _compile(src)
	_check(s.variables.size() == 3 and s.variables[2].string_value == "hi" and s.variables[1].float_value == 1.5, "symbol defaults recorded")

func _test_goto_loops() -> void:
	var src := "symbols { int i$; } code { M$() { goto start$; Capture(99); start$: i$ = 0; loop$: Capture(i$); i$ = i$ + 1; if (i$ < 3) { goto loop$; } } }"
	_check(_run_src(src) == [0, 1, 2], "forward and backward goto (got %s)" % [captured])

func _test_wait() -> void:
	_fresh_vm()
	var s := _compile("{ wait SetTimerSeconds(1.0); SetFlag(\"done\"); wait { SetTimerSeconds(1); SetTimerSeconds(2); } Capture(1); wait; }")
	var ops := _ops(s)
	_check(ops.slice(0, 2) == ["BeginWait", "PushF 1"] or ops[0] == "BeginWait", "wait emits BeginWait first")
	var id := vm.execute(s)
	_check(vm.is_thread_running(id) and pending.size() == 1 and not flags.has("done"), "wait blocks on the timer")
	pending[0].call()
	_check(flags.has("done") and pending.size() == 3, "resumes, then waits on both timers in a wait block")
	pending[1].call()
	_check(captured.is_empty(), "still waiting for the second timer")
	pending[2].call()
	_check(captured == [1] and not vm.is_thread_running(id), "wait block completes")

func _test_conditions() -> void:
	_fresh_vm()
	var c := SheepCompiler.new(SIGS)
	var cond := c.compile_condition("{IsCurrentTime(\"110a\") ||IsCurrentTime(\"207a\")}")
	_check(cond != null and vm.evaluate(cond), "SIF-style condition true")
	cond = c.compile_condition("{!IsCurrentTime(\"110a\") && GetFlag(\"x\")}")
	_check(cond != null and not vm.evaluate(cond), "condition false")
	flags["x"] = true
	cond = c.compile_condition("{(IsCurrentTime(\"207a\")==0) && GetFlag(\"X\")}")
	_check(cond != null and vm.evaluate(cond), "parenthesised comparison condition")
	cond = c.compile_condition("{ n$ == 7 && v$ == 2 }")
	_check(cond != null and vm.evaluate(cond, 7, 2) and not vm.evaluate(cond, 7, 3), "eval husk exposes n$/v$")

func _test_full_script_layout() -> void:
	var s := _compile("symbols { int a$; } code { First$() { Capture(1); } Second$() { Capture(2); return; } }")
	var ops := _ops(s)
	var second: int = s.functions["Second$"]
	_check(s.functions["First$"] == 0 and second > 0, "function offsets")
	# Implicit ReturnV then 4 SitnSpins after each function (gengine/original layout).
	_check(ops.slice(4, 9) == ["ReturnV", "SitnSpin", "SitnSpin", "SitnSpin", "SitnSpin"], "implicit return + 4 SitnSpin (got %s)" % [ops])
	_check(ops.slice(ops.size() - 5) == ["ReturnV", "SitnSpin", "SitnSpin", "SitnSpin", "SitnSpin"], "explicit return not doubled")
	_fresh_vm()
	vm.execute(s, "Second")
	_check(captured == [2], "compiled function runs by name")
	# Snippets start at offset 0 with no function table entry.
	var snip := _compile("{ Capture(5); }")
	_check(snip.functions.is_empty() and _ops(snip).back() == "Pop", "snippet: no entry, no implicit return")

func _test_lexing() -> void:
	var src := "// comment\n{ /* block\ncomment */ IF (1) { CAPTURE(1); } ELSE { capture(2); } CaptureS(|<odd string>|); WAIT SetTimerSeconds(0.5); }"
	_fresh_vm()
	var s := _compile(src)
	_check(s != null, "case-insensitive keywords and sysfuncs, comments, |< >| strings")
	if s != null:
		vm.execute(s)
		_check(captured == [1, "odd string"], "lexing result runs (got %s)" % [captured])

func _test_errors() -> void:
	var cases := {
		"{ NoSuchFunc(1); }": "not found in export table",
		"{ Capture(1, 2); }": "takes 1 parameters",
		"{ Capture(\"x\"); }": "cannot pass string",
		"{ Capture(x$); }": "not found in symbol definitions",
		"{ goto nowhere$; }": "never defined",
		"{ Capture(1) ": "expected",
		"{ Capture(\"a\" + 1); }": "needs int or float",
	}
	for src: String in cases:
		var c := SheepCompiler.new(SIGS)
		var s := c.compile(src, "ERR")
		_check(s == null and "\n".join(c.errors).contains(cases[src]), "error for %s (got %s)" % [src, c.errors])
