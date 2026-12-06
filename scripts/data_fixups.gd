class_name GK3DataFixups
extends RefCounted

# Deliberate fixes for bugs in the shipped game data (not in the original
# engine). Every entry matches the shipped text exactly, so it does nothing if
# the data differs. Keep this list short, and document every entry in the
# roadmap ("Shipped-data bug fixes").

# ---- SIF section conditions ----
# Matched by canonical section name and condition text (whitespace and case
# ignored).
#
# DIN207A.SIF [MODELS]: the breakfast diners' table props (plates, forks,
# glasses, cups) use the [ACTORS] condition of the diners without its final
# `|| !GetFlag("vampire")`. Once Grace has set up the tour (KnockMosTour, asked
# Madeline about the tour group, introduced herself to the Abbé, has the HBHG
# book) but before "vampire" is set, the diners still sit and eat
# (MadDinGrabFrk, VitDinEat1, ...) with every table prop missing. The fix adds
# the missing term so the props come in and go out with the diners.
const _CONDITION_FIXES := [
	{
		"section": "models",
		"condition": "{!GetFlag(\"KnockMosTour\") || (GetTopicCount(\"buthane\",\"t_tour_group\") == 0) || (GetTopicCount(\"abbe\",\"t_introduce\") == 0) || !DoesGraceHaveInvItem(\"hbhg_book\")}",
		"replacement": "{!GetFlag(\"KnockMosTour\") || (GetTopicCount(\"buthane\",\"t_tour_group\") == 0) || (GetTopicCount(\"abbe\",\"t_introduce\") == 0) || !DoesGraceHaveInvItem(\"hbhg_book\") || !GetFlag(\"vampire\")}",
	},
]

# ---- Text strings (typos) ----
# file -> [{ section, key (lower case), find, replace }]; `find` must occur in
# the value.
#
# ESIDNEY.TXT [Translate Screen] AbbeTapeT1, the Arnaud tape translation:
# "I must spreak with the Grand Master."
const _TEXT_FIXES := {
	"ESIDNEY.TXT": [
		{ "section": "translate screen", "key": "abbetapet1", "find": "spreak", "replace": "speak" },
	],
}

# ---- NVC [LOGIC] case conditions ----
# file (upper case) -> case name (upper case) -> { condition: the shipped text,
# replacement }. Matched like SIF conditions (whitespace and case ignored).
#
# MS3_ALL.NVC LOOKED_UP_ASMODEUS_ON_SIDNEY: a copy of NOT_LOOKED_UP_ASMODEUS
# (`!GetFlag("Asmodeus")`). Before Grace looks Asmodeus up on Sidney, both
# match and the alphabetical tie-break plays the "after" line ("That's Asmodeus,
# demon guardian of lost treasure"). After it, neither matches, so Gabriel's
# ego-less SEEN/NOT_SEEN_DEVIL_IN_CHURCH lines play in Grace's voice slot
# ("It's an angel holdin' a devil in chains"). The fix drops the `!`.
const _NVC_LOGIC_FIXES := {
	"MS3_ALL.NVC": {
		"LOOKED_UP_ASMODEUS_ON_SIDNEY": {
			"condition": "{!GetFlag(\"Asmodeus\") && IsCurrentEgo(\"GRACE\")}",
			"replacement": "{GetFlag(\"Asmodeus\") && IsCurrentEgo(\"GRACE\")}",
		},
	},
}

# The condition to compile for an NVC [LOGIC] case.
static func fix_nvc_logic(nvc_name: String, case_name: String, condition: String) -> String:
	var fix: Dictionary = _NVC_LOGIC_FIXES.get(nvc_name.get_file().to_upper(), {}).get(case_name.to_upper(), {})
	if not fix.is_empty() and _squash(fix.condition) == _squash(condition):
		return fix.replacement
	return condition

# ---- Font bitmap line heights ----
# bitmap name (upper case) -> { size: the shipped bitmap's size, line_height }.
# The loader steps lines by bitmap height / Line Count (GK3.exe FUN_00495908,
# gengine Font::Load) and reads each line's glyph markers from that row.
#
# F_TIMES_R_I_12 (F_TIMES_I.FON, Sidney's italic Times): the bitmap is 491x51
# with Line Count=3, but its lines are 16 rows apart (markers on rows 0, 16
# and 32; rows 48-50 are empty padding). At 51/3 = 17, row 17 has no markers,
# so the punctuation line and most accented letters get no glyphs
# (74 of 181), and the next lookups are taken from the wrong line.
const _FONT_LINE_HEIGHTS := {
	"F_TIMES_R_I_12": { "size": Vector2i(491, 51), "line_height": 16 },
}

# The line height for a font bitmap: the fixup when the name and size match
# the shipped bitmap, else `default_height`.
static func font_line_height(bitmap_name: String, image_size: Vector2i, default_height: int) -> int:
	var fix: Dictionary = _FONT_LINE_HEIGHTS.get(bitmap_name.get_basename().to_upper(), {})
	if fix.is_empty() or fix.size != image_size:
		return default_height
	return int(fix.line_height)

static func _squash(text: String) -> String:
	return text.replace(" ", "").replace("\t", "").to_lower()

# The condition to evaluate for a SIF section header (`section` is the
# canonical lower-case name, e.g. "models").
static func fix_condition(section: String, condition: String) -> String:
	var key := _squash(condition)
	for fix: Dictionary in _CONDITION_FIXES:
		if fix.section == section and _squash(fix.condition) == key:
			return fix.replacement
	return condition

# Fixes typos in place in a parsed text file: { section (lower) -> { key (lower) -> value } }.
static func fix_text(file_name: String, sections: Dictionary) -> void:
	for fix: Dictionary in _TEXT_FIXES.get(file_name.get_file().to_upper(), []):
		var section: Dictionary = sections.get(fix.section, {})
		var value := str(section.get(fix.key, ""))
		if value.contains(fix.find):
			section[fix.key] = value.replace(fix.find, fix.replace)
