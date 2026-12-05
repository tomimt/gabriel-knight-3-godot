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
