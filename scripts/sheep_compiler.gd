extends RefCounted
class_name SheepCompiler

# SheepCompiler — compiles Sheep source text to a SheepScript runnable by SheepVM.
#
# GK3 ships its .shp scripts precompiled, but NVC action scripts
# (script={wait CallSheep("r25_all", "PlaceEgo$");}), NVC [LOGIC] cases and SIF
# section conditions ([MODELS={IsCurrentTime("110a")}]) are Sheep source that the
# game compiles at runtime.
#
# Grammar and code generation follow gengine's sheep.l / sheep.yy /
# SheepScriptBuilder.cpp, with these conventions taken from the original
# compiler's output in the shipped bytecode instead:
#   - int arguments for float parameters are converted with IToF after all
#     arguments are pushed, deepest first (IToF <distance from top>), e.g.
#     SetTimerSeconds(2) -> PushI 2; IToF 0; PushI 1; CallSysV.
#   - mixed int/float arithmetic converts the int operand (gengine converts
#     the wrong stack slot; no shipped script does mixed arithmetic).
#
# Source forms:
#   symbols { int a$ = 1; string s$; } code { Main$() { ... } }   full script
#   { statements }                                                 NVC snippet (offset 0)
#   compile_condition("{ expr }")                                  eval husk with n$/v$
#
# Sysfunc signatures are required at compile time (to choose the call opcode and
# check arguments): pass the table from GK3ExeTables.load_sysfunc_signatures().

const Op := SheepVM.Op
const T_VOID := 0
const T_INT := 1
const T_FLOAT := 2
const T_STRING := 3

# Eval husk, as gengine SheepManager::CompileEval: the condition is the body of X$.
const EVAL_HUSK := "symbols { int n$ = 0; int v$ = 0; } code { X$() %s }"

var signatures := {}            # name(lower) -> { name, return_type, arg_types }
var errors := PackedStringArray()

# Lexer state
var _tokens: Array = []         # [{type, text, value, line}]
var _pos := 0
var _source_name := ""

# Builder state
var _code := PackedByteArray()
var _imports: Array = []
var _import_index := {}         # name(lower) -> index
var _strings := {}              # offset -> text
var _string_offsets := {}       # text -> offset
var _string_bytes := 0
var _variables: Array = []
var _variable_index := {}       # name(lower) -> index
var _functions := {}
var _labels := {}               # name(lower) -> offset
var _label_fixups := {}         # name(lower) -> [operand positions]


func _init(signature_table: Dictionary = {}) -> void:
	signatures = signature_table


# Compiles source text. Returns null (with `errors` filled) on failure.
func compile(source: String, script_name := "Sheep") -> SheepScript:
	_reset(script_name)
	if not _tokenize(source):
		return null
	_parse_script()
	if not errors.is_empty():
		return null
	for label: String in _label_fixups:
		_error_at(0, "goto label '%s' is never defined" % label)
	if not errors.is_empty():
		return null
	var script := SheepScript.new()
	script.script_name = script_name
	script.source_text = source
	script.bytecode = _code
	script.sys_imports = _imports
	script.string_consts = _strings
	script.variables = _variables
	script.functions = _functions
	return script

# Compiles a condition like "{ IsCurrentTime(\"110a\") }" for SheepVM.evaluate().
func compile_condition(condition: String, script_name := "Case Evaluation") -> SheepScript:
	return compile(EVAL_HUSK % condition, script_name)


# ---- Lexer (gengine sheep.l; keywords are case-insensitive) ----

# "yield" is not in gengine's lexer, but shipped NVC data uses it (DIN106P.NVC: {Yield;}).
const KEYWORDS := ["symbols", "code", "int", "float", "string", "return", "wait", "if", "else", "goto", "breakpoint", "sitnspin", "yield"]

func _tokenize(src: String) -> bool:
	var i := 0
	var line := 1
	var n := src.length()
	while i < n:
		var c := src[i]
		if c == "\n":
			line += 1
			i += 1
		elif c == " " or c == "\t" or c == "\r":
			i += 1
		elif src.substr(i, 2) == "//":
			while i < n and src[i] != "\n":
				i += 1
		elif src.substr(i, 2) == "/*":
			var close := src.find("*/", i + 2)
			if close < 0:
				close = n
			line += src.substr(i, close - i).count("\n")
			i = close + 2
		elif c == "\"":
			# "..." with backslash escapes kept verbatim (flex rule \"([^\\\"]|\\.)*\").
			var j := i + 1
			while j < n and src[j] != "\"":
				j += 2 if src[j] == "\\" else 1
			if j >= n:
				_error_at(line, "unterminated string")
				return false
			_push_token("string", src.substr(i + 1, j - i - 1), line)
			line += src.substr(i, j - i).count("\n")
			i = j + 1
		elif src.substr(i, 2) == "|<":
			var close := src.find(">|", i + 2)
			if close < 0:
				_error_at(line, "unterminated |< >| string")
				return false
			_push_token("string", src.substr(i + 2, close - i - 2), line)
			i = close + 2
		elif _is_digit(c) or (c == "-" and i + 1 < n and _is_digit(src[i + 1]) and _minus_is_unary()):
			var j := i + 1
			while j < n and _is_digit(src[j]):
				j += 1
			if j + 1 < n and src[j] == "." and _is_digit(src[j + 1]):
				j += 1
				while j < n and _is_digit(src[j]):
					j += 1
				_push_token("float", src.substr(i, j - i), line, src.substr(i, j - i).to_float())
			else:
				_push_token("int", src.substr(i, j - i), line, src.substr(i, j - i).to_int())
			i = j
		elif _is_alpha(c):
			var j := i + 1
			while j < n and (_is_alpha(src[j]) or _is_digit(src[j]) or src[j] == "_"):
				j += 1
			var word := src.substr(i, j - i)
			if j < n and src[j] == "$":
				_push_token("userid", word + "$", line)
				j += 1
			elif KEYWORDS.has(word.to_lower()):
				_push_token(word.to_lower(), word, line)
			else:
				_push_token("sysid", word, line)
			i = j
		else:
			var two := src.substr(i, 2)
			if two in ["==", "!=", ">=", "<=", "&&", "||"]:
				_push_token(two, two, line)
				i += 2
			elif c in [";", ",", ":", "(", ")", "{", "}", "=", "+", "-", "*", "/", "%", ">", "<", "!"]:
				_push_token(c, c, line)
				i += 1
			else:
				_error_at(line, "bad input character '%s'" % c)
				return false
	_push_token("eof", "", line)
	return true

# A '-' directly before digits is part of a negative literal (flex -?[0-9]+),
# unless it follows an operand, where it's a binary minus ("a$-1").
func _minus_is_unary() -> bool:
	if _tokens.is_empty():
		return true
	return not (_tokens.back().type in ["int", "float", "string", "userid", ")"])

func _push_token(type: String, text: String, line: int, value: Variant = null) -> void:
	_tokens.append({ "type": type, "text": text, "value": value, "line": line })

static func _is_digit(c: String) -> bool:
	return c >= "0" and c <= "9"

static func _is_alpha(c: String) -> bool:
	return (c >= "a" and c <= "z") or (c >= "A" and c <= "Z")


# ---- Parser ----

func _peek(offset := 0) -> Dictionary:
	return _tokens[mini(_pos + offset, _tokens.size() - 1)]

func _at(type: String) -> bool:
	return _peek().type == type

func _accept(type: String) -> bool:
	if _at(type):
		_pos += 1
		return true
	return false

func _expect(type: String, what := "") -> Dictionary:
	var tok := _peek()
	if tok.type != type:
		_error_at(tok.line, "expected %s, got '%s'" % [what if what != "" else "'%s'" % type, tok.text if tok.type != "eof" else "end of input"])
		# Skip one token so parsing always makes progress.
		if tok.type != "eof":
			_pos += 1
		return {}
	_pos += 1
	return tok

func _parse_script() -> void:
	if _at("{"):
		# NVC snippet / anonymous function: code at offset 0, no entry, no implicit return.
		_pos += 1
		_parse_statements_until("}")
		_expect("}")
	else:
		if _accept("symbols"):
			_expect("{")
			while not _at("}") and not _at("eof"):
				_parse_symbol_decl()
			_expect("}")
		if _accept("code"):
			_expect("{")
			while not _at("}") and not _at("eof"):
				_parse_function()
			_expect("}")
	if not _at("eof"):
		_error_at(_peek().line, "unexpected '%s' after end of script" % _peek().text)

func _parse_symbol_decl() -> void:
	var type_tok := _peek()
	var type := { "int": T_INT, "float": T_FLOAT, "string": T_STRING }.get(type_tok.type, T_VOID) as int
	if type == T_VOID:
		_error_at(type_tok.line, "expected int, float or string declaration")
		_pos += 1
		return
	_pos += 1
	while true:
		var name_tok := _expect("userid", "variable name ending in $")
		if name_tok.is_empty():
			return
		var entry := { "name": name_tok.text, "type": type, "int_value": 0, "float_value": 0.0, "string_value": "" }
		if _accept("="):
			var value_tok := _peek()
			_pos += 1
			match type:
				T_INT:
					if value_tok.type != "int":
						_error_at(value_tok.line, "int variable needs an int default")
					entry.int_value = int(value_tok.value) if value_tok.type == "int" else 0
				T_FLOAT:
					if value_tok.type != "float" and value_tok.type != "int":
						_error_at(value_tok.line, "float variable needs a numeric default")
					entry.float_value = float(value_tok.value) if value_tok.value != null else 0.0
				T_STRING:
					if value_tok.type != "string":
						_error_at(value_tok.line, "string variable needs a string default")
					entry.string_value = value_tok.text
					_string_const(value_tok.text)
		if _variable_index.has(name_tok.text.to_lower()):
			_error_at(name_tok.line, "variable '%s' already declared" % name_tok.text)
		_variable_index[name_tok.text.to_lower()] = _variables.size()
		_variables.append(entry)
		if not _accept(","):
			break
	_expect(";")

func _parse_function() -> void:
	var name_tok := _expect("userid", "function name ending in $")
	if name_tok.is_empty():
		return
	_expect("(")
	_expect(")")
	_functions[name_tok.text] = _code.size()
	_expect("{")
	_parse_statements_until("}")
	_expect("}")
	# Implicit return, then four SitnSpins (gengine EndFunction; matches original output).
	if _code.is_empty() or _code[_code.size() - 1] != Op.RETURN_V:
		_emit(Op.RETURN_V)
	for i in 4:
		_emit(Op.SITN_SPIN)

func _parse_statements_until(closer: String) -> void:
	while not _at(closer) and not _at("eof"):
		var before := _pos
		_parse_statement()
		if _pos == before:
			_pos += 1  # defensive: never loop forever on a bad token

func _parse_statement() -> void:
	var tok := _peek()
	match tok.type:
		";":
			_pos += 1
		"{":
			_pos += 1
			_parse_statements_until("}")
			_expect("}")
		"return":
			_pos += 1
			_expect(";")
			_emit(Op.RETURN_V)
		"breakpoint":
			_pos += 1
			_expect(";")
			_emit(Op.DEBUG_BREAKPOINT)
		"sitnspin":
			_pos += 1
			_expect(";")
			_emit(Op.SITN_SPIN)
		"yield":
			_pos += 1
			_expect(";")
			_emit(Op.YIELD)
		"goto":
			_pos += 1
			var label := _expect("userid", "label name")
			_expect(";")
			if not label.is_empty():
				_emit_goto(label.text)
		"wait":
			_pos += 1
			_emit(Op.BEGIN_WAIT)
			if _accept(";"):
				pass
			elif _at("{"):
				_pos += 1
				_parse_statements_until("}")
				_expect("}")
			elif _at("sysid"):
				_parse_sysfunc_call()
			else:
				_error_at(tok.line, "wait must be followed by ';', a function call or a block")
			_emit(Op.END_WAIT)
		"if":
			_parse_if()
		"userid":
			if _peek(1).type == "=":
				_pos += 2
				var type := _parse_expr()
				_expect(";")
				_emit_store(tok.text, type, tok.line)
			elif _peek(1).type == ":":
				_pos += 2
				_define_label(tok.text, tok.line)
			else:
				_parse_expr()  # expression statement; value stays on the stack (like the original)
		_:
			_parse_expr()

func _parse_if() -> void:
	# if (cond) { } [else if (cond) { }]* [else { }]   (gengine Begin/EndIfBlock)
	var end_fixups: Array[int] = []
	while true:
		_expect("if")
		_expect("(")
		_parse_expr()
		_expect(")")
		var skip := _emit_with_operand(Op.BRANCH_IF_ZERO, -1)
		_parse_block()
		end_fixups.append(_emit_with_operand(Op.BRANCH, -1))
		_patch(skip, _code.size())
		if not _accept("else"):
			break
		if not _at("if"):
			_parse_block()
			break
	for at in end_fixups:
		_patch(at, _code.size())

func _parse_block() -> void:
	_expect("{")
	_parse_statements_until("}")
	_expect("}")


# ---- Expressions (precedence from sheep.yy: || < && < ==,!= < relational < +,- < *,/,% < unary) ----

func _parse_expr() -> int:
	return _parse_binary(0)

const LEVELS := [["||"], ["&&"], ["==", "!="], ["<", "<=", ">", ">="], ["+", "-"], ["*", "/", "%"]]

func _parse_binary(level: int) -> int:
	if level >= LEVELS.size():
		return _parse_unary()
	var left := _parse_binary(level + 1)
	while LEVELS[level].has(_peek().type):
		var op_tok := _peek()
		_pos += 1
		var right := _parse_binary(level + 1)
		left = _emit_binary(op_tok.type, left, right, op_tok.line)
	return left

func _parse_unary() -> int:
	var tok := _peek()
	if _accept("!"):
		var t := _parse_unary()
		_emit(Op.NOT)
		return t
	if _accept("-"):
		var t := _parse_unary()
		match t:
			T_INT: _emit(Op.NEG_I)
			T_FLOAT: _emit(Op.NEG_F)
			_: _error_at(tok.line, "'-' operator not allowed on this expression")
		return t
	return _parse_primary()

func _parse_primary() -> int:
	var tok := _peek()
	match tok.type:
		"int":
			_pos += 1
			_emit_with_operand(Op.PUSH_I, int(tok.value))
			return T_INT
		"float":
			_pos += 1
			_emit(Op.PUSH_F)
			var at := _code.size()
			_code.resize(at + 4)
			_code.encode_float(at, float(tok.value))
			return T_FLOAT
		"string":
			_pos += 1
			_emit_with_operand(Op.PUSH_S, _string_const(tok.text))
			_emit(Op.GET_STRING)
			return T_STRING
		"userid":
			_pos += 1
			return _emit_load(tok.text, tok.line)
		"sysid":
			return _parse_sysfunc_call()
		"(":
			_pos += 1
			var t := _parse_expr()
			_expect(")")
			return t
	_error_at(tok.line, "unexpected '%s' in expression" % (tok.text if tok.type != "eof" else "end of input"))
	if tok.type != "eof":
		_pos += 1
	return T_VOID

func _parse_sysfunc_call() -> int:
	var name_tok := _expect("sysid", "function name")
	_expect("(")
	var arg_types: Array[int] = []
	if not _at(")"):
		arg_types.append(_parse_expr())
		while _accept(","):
			arg_types.append(_parse_expr())
	_expect(")")
	if name_tok.is_empty():
		return T_VOID
	var sig: Dictionary = signatures.get(String(name_tok.text).to_lower(), {})
	if sig.is_empty():
		_error_at(name_tok.line, "system function '%s' not found in export table" % name_tok.text)
		return T_VOID
	var expected: Array = sig.arg_types
	if arg_types.size() != expected.size():
		_error_at(name_tok.line, "%s takes %d parameters, got %d" % [sig.name, expected.size(), arg_types.size()])
		return T_VOID
	# Convert after all args are pushed, deepest first (original compiler output).
	for i in expected.size():
		var want := int(expected[i])
		var have := arg_types[i]
		var depth := expected.size() - 1 - i
		if want == have:
			continue
		if want == T_FLOAT and have == T_INT:
			_emit_with_operand(Op.I_TO_F, depth)
		elif want == T_INT and have == T_FLOAT:
			_emit_with_operand(Op.F_TO_I, depth)
		else:
			_error_at(name_tok.line, "argument %d of %s: cannot pass %s for %s" % [i + 1, sig.name, _type_name(have), _type_name(want)])
	_emit_with_operand(Op.PUSH_I, expected.size())
	var ret := int(sig.return_type)
	var opcode: int = [Op.CALL_SYS_V, Op.CALL_SYS_I, Op.CALL_SYS_F, Op.CALL_SYS_S][ret]
	_emit_with_operand(opcode, _import(sig))
	if ret == T_VOID:
		_emit(Op.POP)  # void calls push a dummy value (CallSysFunctionV)
	return ret


# ---- Code generation helpers ----

func _emit(op: int) -> void:
	_code.append(op)

func _emit_with_operand(op: int, operand: int) -> int:
	_code.append(op)
	var at := _code.size()
	_code.resize(at + 4)
	_code.encode_s32(at, operand)
	return at

func _patch(operand_at: int, value: int) -> void:
	_code.encode_s32(operand_at, value)

func _emit_binary(op: String, left: int, right: int, line: int) -> int:
	if left == T_STRING or right == T_STRING or left == T_VOID or right == T_VOID:
		_error_at(line, "operator '%s' needs int or float operands" % op)
		return T_VOID
	if op in ["&&", "||", "%"]:
		if left == T_FLOAT or right == T_FLOAT:
			_error_at(line, "operator '%s' needs int operands" % op)
		_emit({ "&&": Op.AND, "||": Op.OR, "%": Op.MOD }[op])
		return T_INT
	var is_float := left == T_FLOAT or right == T_FLOAT
	if is_float and left == T_INT:
		_emit_with_operand(Op.I_TO_F, 1)  # left operand is below the top
	elif is_float and right == T_INT:
		_emit_with_operand(Op.I_TO_F, 0)
	var ops := {
		"+": [Op.ADD_I, Op.ADD_F], "-": [Op.SUB_I, Op.SUB_F], "*": [Op.MUL_I, Op.MUL_F], "/": [Op.DIV_I, Op.DIV_F],
		"==": [Op.EQ_I, Op.EQ_F], "!=": [Op.NE_I, Op.NE_F], "<": [Op.LT_I, Op.LT_F], "<=": [Op.LE_I, Op.LE_F],
		">": [Op.GT_I, Op.GT_F], ">=": [Op.GE_I, Op.GE_F],
	}
	_emit(ops[op][1 if is_float else 0])
	if op in ["+", "-", "*", "/"]:
		return T_FLOAT if is_float else T_INT
	return T_INT  # comparisons always push an int

func _emit_load(name: String, line: int) -> int:
	var index: int = _variable_index.get(name.to_lower(), -1)
	if index < 0:
		_error_at(line, "user identifier '%s' not found in symbol definitions" % name)
		return T_VOID
	var type := int(_variables[index].type)
	_emit_with_operand([0, Op.LOAD_I, Op.LOAD_F, Op.LOAD_S][type], index)
	return type

func _emit_store(name: String, value_type: int, line: int) -> void:
	var index: int = _variable_index.get(name.to_lower(), -1)
	if index < 0:
		_error_at(line, "user identifier '%s' not found in symbol definitions" % name)
		return
	var type := int(_variables[index].type)
	if type == T_FLOAT and value_type == T_INT:
		_emit_with_operand(Op.I_TO_F, 0)
	elif type == T_INT and value_type == T_FLOAT:
		_emit_with_operand(Op.F_TO_I, 0)
	elif type != value_type:
		_error_at(line, "cannot assign %s expression to %s variable '%s'" % [_type_name(value_type), _type_name(type), name])
		return
	_emit_with_operand([0, Op.STORE_I, Op.STORE_F, Op.STORE_S][type], index)

func _define_label(name: String, line: int) -> void:
	var key := name.to_lower()
	if _labels.has(key):
		_error_at(line, "label '%s' already exists" % name)
		return
	_labels[key] = _code.size()
	for at: int in _label_fixups.get(key, []):
		_patch(at, _code.size())
	_label_fixups.erase(key)

func _emit_goto(name: String) -> void:
	var key := name.to_lower()
	if _labels.has(key):
		_emit_with_operand(Op.BRANCH_GOTO, _labels[key])
	else:
		var at := _emit_with_operand(Op.BRANCH_GOTO, -1)
		if not _label_fixups.has(key):
			_label_fixups[key] = []
		_label_fixups[key].append(at)

# String constants are addressed by byte offset; "" is always first (gengine builder).
func _string_const(text: String) -> int:
	if _string_offsets.has(text):
		return _string_offsets[text]
	var offset := _string_bytes
	_string_offsets[text] = offset
	_strings[offset] = text
	_string_bytes += text.to_ascii_buffer().size() + 1
	return offset

func _import(sig: Dictionary) -> int:
	var key := String(sig.name).to_lower()
	if not _import_index.has(key):
		_import_index[key] = _imports.size()
		_imports.append({ "name": sig.name, "return_type": int(sig.return_type), "arg_types": sig.arg_types.duplicate() })
	return _import_index[key]

static func _type_name(t: int) -> String:
	return ["void", "int", "float", "string"][clampi(t, 0, 3)]

func _error_at(line: int, message: String) -> void:
	errors.append("%s(%d): %s" % [_source_name, line, message])

func _reset(script_name: String) -> void:
	errors.clear()
	_tokens.clear()
	_pos = 0
	_source_name = script_name
	_code = PackedByteArray()
	_imports = []
	_import_index.clear()
	_strings = {}
	_string_offsets.clear()
	_string_bytes = 0
	_variables = []
	_variable_index.clear()
	_functions = {}
	_labels.clear()
	_label_fixups.clear()
	_string_const("")
