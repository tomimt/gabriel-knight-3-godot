extends SceneTree

# Checks for scripts/data_fixups.gd (deliberate fixes for shipped data bugs)
# and its hook in asset_loader.decode_gk3_sif. Synthetic SIF text.
# Run with: godot --headless --path <project> --script res://tests/test_data_fixups.gd

var _checks := 0
var _failures := 0

const DIN_MODELS_COND := "{!GetFlag(\"KnockMosTour\") || (GetTopicCount(\"buthane\",\"t_tour_group\") == 0) || (GetTopicCount(\"abbe\",\"t_introduce\") == 0) || !DoesGraceHaveInvItem(\"hbhg_book\")}"

func _init() -> void:
	_test_fix_condition()
	_test_decode_hook()
	_test_text_fix()
	_test_font_line_height()
	_test_nvc_logic_fix()
	print("data fixups tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _test_fix_condition() -> void:
	var fixed := GK3DataFixups.fix_condition("models", DIN_MODELS_COND)
	_check(fixed.ends_with("|| !GetFlag(\"vampire\")}"), "DIN207A props get the diners' vampire term (got %s)" % fixed)
	var spaced := DIN_MODELS_COND.replace(" || ", "||").replace("{!", "{ !")
	_check(GK3DataFixups.fix_condition("models", spaced) == fixed, "whitespace doesn't matter")
	_check(GK3DataFixups.fix_condition("actors", DIN_MODELS_COND) == DIN_MODELS_COND, "only the [MODELS] section")
	var other := "{IsCurrentTime(\"207a\")}"
	_check(GK3DataFixups.fix_condition("models", other) == other, "other conditions unchanged")
	_check(GK3DataFixups.fix_condition("models", fixed) == fixed, "already-fixed text unchanged")

func _test_decode_hook() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	# State of the bug report: tour set up (all four terms false), vampire not set.
	loader.sif_condition_evaluator = func(cond: String) -> bool:
		return cond.contains("!GetFlag(\"vampire\")")
	var sif := "[ACTORS={%s || !GetFlag(\"vampire\")}]\nmodel=mad,noun=BUTHANE\n\n[MODELS=%s]\nmodel=madfork,type=prop, hidden\n" % [DIN_MODELS_COND.substr(1, DIN_MODELS_COND.length() - 2), DIN_MODELS_COND]
	var result: Dictionary = loader.decode_gk3_sif(sif.to_utf8_buffer())
	_check(result.actors.size() == 1, "diners present (%d)" % result.actors.size())
	_check(result.models.size() == 1 and str(result.models[0].get("model", "")) == "madfork", "their props come with them (got %s)" % [result.models])
	loader.free()

func _test_text_fix() -> void:
	var sections := GK3SidneyFiles.parse_text("[Translate Screen]
AbbeTapeT1		= Hello.  Arnaud here.  I must spreak with the Grand Master.
Other = spreak
")
	GK3DataFixups.fix_text("ESIDNEY.TXT", sections)
	_check(str(sections["translate screen"]["abbetapet1"]) == "Hello.  Arnaud here.  I must speak with the Grand Master.", "Arnaud tape typo fixed (got %s)" % sections["translate screen"]["abbetapet1"])
	_check(str(sections["translate screen"]["other"]) == "spreak", "only the listed key")
	var other_file := GK3SidneyFiles.parse_text("[Translate Screen]
AbbeTapeT1 = spreak
")
	GK3DataFixups.fix_text("OTHER.TXT", other_file)
	_check(str(other_file["translate screen"]["abbetapet1"]) == "spreak", "only the listed file")
	var missing := {}
	GK3DataFixups.fix_text("ESIDNEY.TXT", missing)
	_check(missing.is_empty(), "missing section is fine")

func _test_font_line_height() -> void:
	var shipped := Vector2i(491, 51)
	_check(GK3DataFixups.font_line_height("f_times_r_i_12", shipped, 17) == 16, "italic Times: lines 16 rows apart")
	_check(GK3DataFixups.font_line_height("F_TIMES_R_I_12.BMP", shipped, 17) == 16, "name case and extension don't matter")
	_check(GK3DataFixups.font_line_height("F_TIMES_R_I_12", Vector2i(491, 48), 16) == 16, "a different bitmap size keeps the default")
	_check(GK3DataFixups.font_line_height("TIMES_B_12", Vector2i(507, 51), 17) == 17, "other fonts keep the default")

func _test_nvc_logic_fix() -> void:
	var shipped := "{!GetFlag(\"Asmodeus\") && IsCurrentEgo(\"GRACE\")}"
	var fixed := GK3DataFixups.fix_nvc_logic("MS3_ALL.NVC", "LOOKED_UP_ASMODEUS_ON_SIDNEY", shipped)
	_check(fixed == "{GetFlag(\"Asmodeus\") && IsCurrentEgo(\"GRACE\")}", "Asmodeus 'looked up' case checks the flag (got %s)" % fixed)
	_check(GK3DataFixups.fix_nvc_logic("ms3_all.nvc", "looked_up_asmodeus_on_sidney", shipped.replace(" ", "")) == fixed, "case and whitespace don't matter")
	_check(GK3DataFixups.fix_nvc_logic("MS3_ALL.NVC", "NOT_LOOKED_UP_ASMODEUS", shipped) == shipped, "only the listed case")
	_check(GK3DataFixups.fix_nvc_logic("MS3110A.NVC", "LOOKED_UP_ASMODEUS_ON_SIDNEY", shipped) == shipped, "only the listed file")
	_check(GK3DataFixups.fix_nvc_logic("MS3_ALL.NVC", "LOOKED_UP_ASMODEUS_ON_SIDNEY", "{GetFlag(\"x\")}") == "{GetFlag(\"x\")}", "different text: left alone")
