extends RefCounted
class_name GK3HintBook

# GK3HintBook — the "hints everywhere" option (GameSettings.extended_hints), a
# port addition: the original's hint button only flashes driving-map locations
# (GK3HintRules). This picks the steps still open in the current timeblock and
# hands out their hints in tiers: a vague nudge, a clearer pointer, then the
# solution.
#
# Hints are authored for this port (config/hints.cfg, ConfigFile format; no
# game text). One section per step, in play order:
#
#   [e_110a_r25_tape]                  ; id; a score event label by default
#   timeblock="110A"                   ; one or more, comma-separated
#   ego="Gabriel"                      ; optional: only while playing him/her
#   location="R25"                     ; optional: where it happens (sorts first there)
#   score="e_110a_r25_tape"            ; optional: done once this is scored; a
#                                      ;   comma list means once all are scored
#                                      ;   (default: the id, if it starts with "e_")
#   done="GetFlag(\"X\")"              ; optional Sheep condition: done when true
#   when="GetNounVerbCount(\"A\",\"B\")>0" ; optional Sheep condition: shown only when true
#   hint1="..."  hint2="..."  hint3="..."  ; vague -> direct -> solution
#
# The score events are GK3.exe's own (GameProgress score table): a step is
# relevant only until the game awards it, so hints follow the player's progress
# without any extra bookkeeping.

const TIERS := 3

var entries: Array = []   # [{ id, timeblocks, ego, location, scores, done, when, hints }]
var errors := PackedStringArray()

func load_text(text: String) -> bool:
	entries.clear()
	errors.clear()
	var cfg := ConfigFile.new()
	var err := cfg.parse(text)
	if err != OK:
		errors.append("hints: parse error %d" % err)
		return false
	for id in cfg.get_sections():
		var hints: Array = []
		for i in TIERS:
			var h := str(cfg.get_value(id, "hint%d" % (i + 1), "")).strip_edges()
			if h != "":
				hints.append(h)
		if hints.is_empty():
			errors.append("hints: [%s] has no hint1" % id)
			continue
		var timeblocks := PackedStringArray()
		for tb in str(cfg.get_value(id, "timeblock", "")).split(",", false):
			timeblocks.append(tb.strip_edges().to_upper())
		if timeblocks.is_empty():
			errors.append("hints: [%s] has no timeblock" % id)
			continue
		var scores := PackedStringArray()
		for label in str(cfg.get_value(id, "score", id if id.to_lower().begins_with("e_") else "")).split(",", false):
			if label.strip_edges() != "":
				scores.append(label.strip_edges().to_lower())
		var done := _braced(str(cfg.get_value(id, "done", "")))
		if scores.is_empty() and done == "":
			errors.append("hints: [%s] can never be done (no score or done)" % id)
			continue
		entries.append({
			"id": id,
			"timeblocks": timeblocks,
			"ego": str(cfg.get_value(id, "ego", "")),
			"location": str(cfg.get_value(id, "location", "")).to_upper(),
			"scores": scores,
			"done": done,
			"when": _braced(str(cfg.get_value(id, "when", ""))),
			"hints": hints,
		})
	return errors.is_empty()

# Sheep conditions are compiled like SIF/NVC ones, which come in braces.
static func _braced(condition: String) -> String:
	var c := condition.strip_edges()
	return c if c == "" or c.begins_with("{") else "{%s}" % c

# The steps to hint at now, in play order, those at `location` first.
#   q.scored(label) -> bool       the score event was awarded
#   q.condition(text) -> bool     a Sheep condition holds
func relevant(timeblock: String, ego: String, location: String, q: Dictionary) -> Array:
	var tb := timeblock.to_upper()
	var here: Array = []
	var elsewhere: Array = []
	for e in entries:
		if not (e.timeblocks as PackedStringArray).has(tb):
			continue
		if str(e.ego) != "" and str(e.ego).nocasecmp_to(ego) != 0:
			continue
		if not (e.scores as PackedStringArray).is_empty() and _all_scored(e.scores, q):
			continue
		if str(e.done) != "" and bool(q.condition.call(str(e.done))):
			continue
		if str(e.when) != "" and not bool(q.condition.call(str(e.when))):
			continue
		if str(e.location) != "" and str(e.location) == location.to_upper():
			here.append(e)
		else:
			elsewhere.append(e)
	return here + elsewhere

static func _all_scored(scores: PackedStringArray, q: Dictionary) -> bool:
	for label in scores:
		if not bool(q.scored.call(label)):
			return false
	return true

# Score labels the book refers to that aren't in `score_table` (typos).
func unknown_score_events(score_table: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for e in entries:
		for label in e.scores:
			if not score_table.has(label):
				out.append(label)
	return out
