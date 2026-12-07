extends RefCounted
class_name GK3TimeblockRules

# GK3TimeblockRules — when a timeblock is complete. The original checks this
# on every location change that keeps the timeblock; when the current
# timeblock is complete it moves to the next, and keeps going while the next
# is complete too, then changes once to the last one reached.
#
# Evidence (GK3.exe; analysis doc "Timeblock completion"):
# - SetLocation (sysfunc impl 0x50c5f6) queues a location request (ctor
#   FUN_004a43d5, execute FUN_004a455e) that calls FUN_005206ad(location,
#   timeblock). When the timeblock is unchanged, that loops on
#   FUN_00492266(&location, current, timeblock, 1), advancing the timeblock
#   while it returns true.
# - FUN_00492266 is a switch on the timeblock index (1 = 110A ... 16 = 306P).
#   Each case checks the location index and noun/verb/topic counts
#   (FUN_00491d11 / FUN_00491cdd -> FUN_00491a2e, per ego), flags
#   (FUN_00492ae4), game variables (fields of the progress object), or ego's
#   inventory (FUN_004929ba). 210A rewrites the location (to CSE). It records
#   the last completed timeblock (+0x1bf0) and never completes an earlier one.
# - Indices were decoded with the exe's own name tables: locations 0x6f5f24,
#   nouns 0x6ef250, verbs/topics 0x6f61d4, flags 0x6ee8f4, inventory 0x6f61dc,
#   game variables (FiveMinTimer202p at +0x18f4, LSRState +0x1900,
#   HandshakeSteps +0x1910; offsets inferred from the name order).
# The names below are those decoded values; no exe bytes are copied.
#
# Rule fields:
#   at     location ego must be in ("MAP" = the driving map)
#   needs  conditions, all must hold
#   next   the next timeblock
#   goto   (optional) location to switch to along with the timeblock
#
# Conditions:
#   ["count", noun, verb, n]       noun/verb count >= n
#   ["count_is", noun, verb, n]    noun/verb count == n
#   ["topic", noun, topic, n]      topic count >= n
#   ["topic_is", noun, topic, n]   topic count == n
#   ["flag", name]                 flag set
#   ["item", item]                 ego has the inventory item
#   ["var_is", name, n]            game variable == n
#   ["var_min", name, n]           game variable >= n
#   ["visited", location]          ego's location count this timeblock >= 1
#   ["any", [cond...]] / ["all", [cond...]]

const ORDER := ["110A", "112P", "102P", "104P", "106P", "207A", "210A", "212P", "202P", "205P",
	"202A", "307A", "310A", "312P", "303P", "306P", "309P"]

# The train station lead (Marcie about the Naples train, or "think" at the
# arrivals board, plus bribing the taxi driver) — 102P/104P.
const TRAIN_STATION_LEAD := ["all", [
	["any", [["topic", "MARCIE", "T_TRAIN_FROM_NAPLES", 1], ["count", "ARRIVALS_IN_CU", "THINK", 1]]],
	["count", "TAXI_DRIVER", "WALLET", 1],
]]

const RULES := {
	# ---- Day 1 ----
	"110A": { "at": "RC1", "next": "112P", "needs": [
		["count", "COFFEE_POT", "POUR", 1],
		["count", "SAN_GREAL_WORDS", "LOOK", 1],
		["count", "REGISTER", "READ", 1],
		["any", [["count", "PHONE", "PRINCE_JAMES_CARD", 1], ["count", "OTR_PHONE_2", "PRINCE_JAMES_CARD", 1], ["count", "OTR_PHONE_1", "PRINCE_JAMES_CARD", 1]]],
		["topic", "BUTHANE", "T_CHECK_IN", 2],
		["topic", "GIRARD", "T_HOLY_GRAIL", 1],
		["topic", "LADY_H_ESTELLE", "T_INTRODUCE", 1],
		["topic", "EMILIO", "T_INTRODUCE", 1],
	] },
	"112P": { "at": "RC1", "next": "102P", "needs": [
		["topic", "ABBE", "T_TEMPLARS", 1],
		["topic", "MOSELY", "T_GRACE", 1],
		["topic", "MOSELY", "T_SCHATTENJAGER", 1],
		["any", [["count", "REGISTER", "READ", 2], ["flag", "SeenLHRoomSwitch"]]],
	] },
	"102P": { "at": "MAP", "next": "104P", "needs": [
		["any", [TRAIN_STATION_LEAD, ["topic", "LARRY", "T_TEMPLARS", 1]]],
		# FOLLOW reaches 2 when the chase on the driving map ends.
		["count", "WILKES", "FOLLOW", 2],
		["count", "BUTHANE", "FOLLOW", 2],
	] },
	"104P": { "at": "MOP", "next": "106P", "needs": [
		TRAIN_STATION_LEAD,
		["topic", "LARRY", "T_TEMPLARS", 1],
		["topic", "WILKES", "T_INTRODUCE", 1],
		["count", "VIEW_OF_LHOMME_MORE", "BINOCULARS", 1],
	] },
	"106P": { "at": "R25", "next": "207A", "needs": [
		["var_is", "HandshakeSteps", 6],
		["topic", "GRACE_N_MOSE", "T_ABBE", 1],
	] },
	# ---- Day 2 ----
	"207A": { "at": "R25", "next": "210A", "needs": [
		["topic_is", "BUTHANE", "T_LE_SERPENT_ROUGE", 1],
		["topic_is", "MOSELY", "T_TREASURE", 1],
	] },
	"210A": { "at": "LBY", "next": "212P", "goto": "CSE", "needs": [
		["count", "PARCHMENTS", "PICKUP", 2],
		["count", "GUN_CASE", "OPEN", 1],
		["count", "MAGAZINE", "READ", 1],
		["count", "MAP_IN_CLOSET", "PICKUP", 2],
		["count", "MAID", "FOLLOW", 1],
	] },
	"212P": { "at": "R25", "next": "202P", "needs": [
		["count", "OLD_LADY", "TALK", 1],
	] },
	"202P": { "at": "R25", "next": "205P", "needs": [
		["var_is", "FiveMinTimer202p", 7],
		["count", "ESTELLE", "FOLLOW", 1],
	] },
	"205P": { "at": "HAL", "next": "202A", "needs": [
		["var_min", "LSRState", 6],
	] },
	"202A": { "at": "R25", "next": "307A", "needs": [
		["item", "BLOODLINE_MANUSCRIPT"],
	] },
	# ---- Day 3 ----
	"307A": { "at": "HAL", "next": "310A", "needs": [
		["flag", "End307a"],
	] },
	"310A": { "at": "R25", "next": "312P", "needs": [
		["topic", "GRACE", "T_WILKES", 1],
		["topic", "GRACE", "T_UNICORN", 1],
		["topic", "GRACE", "T_THRONE", 1],
		["topic", "GRACE", "T_HOLY_GRAIL", 1],
		["topic", "GRACE", "T_MANUSCRIPT", 1],
		["topic", "GRACE", "T_PRINCE_JAMES_MEN", 1],
	] },
	"312P": { "at": "DIN", "next": "303P", "needs": [
		["count_is", "VIEW_OF_ORANGE_ROCK", "BINOCULARS", 2],
	] },
	"303P": { "at": "R25", "next": "306P", "needs": [
		["count", "CEILING", "INSPECT", 1],
	] },
	# The exe reads a progress field (+0x87c) >= 1 here that isn't decoded yet;
	# gengine's reading (visited R27 this timeblock) stands in for it.
	"306P": { "at": "R25", "next": "309P", "needs": [
		["visited", "R27"],
	] },
}

var progress = null              # GameProgress-like
var has_item := Callable()       # (item) -> bool, for the current ego
var last_completed := ""         # FUN_00492266 +0x1bf0: never complete an earlier timeblock


static func order_of(timeblock: String) -> int:
	return ORDER.find(timeblock.to_upper())

# The transition the current state calls for: { timeblock, location ("" = stay) },
# or {} when the timeblock isn't complete. Chains through consecutive complete
# timeblocks like FUN_005206ad's loop.
func check() -> Dictionary:
	if progress == null:
		return {}
	var timeblock := str(progress.get_timeblock()).to_upper()
	var location := str(progress.get_location()).to_upper()
	var start_location := location
	var reached := ""
	while true:
		var rule: Dictionary = RULES.get(timeblock, {})
		if rule.is_empty() or not complete(rule, location):
			break
		if last_completed != "" and order_of(timeblock) < order_of(last_completed):
			break
		last_completed = timeblock
		if rule.has("goto"):
			location = str(rule.goto)
		timeblock = str(rule.next)
		reached = timeblock
	if reached == "":
		return {}
	return { "timeblock": reached, "location": location if location != start_location else "" }

func complete(rule: Dictionary, location: String) -> bool:
	if location.nocasecmp_to(str(rule.at)) != 0:
		return false
	for condition in rule.needs:
		if not holds(condition):
			return false
	return true

func holds(condition: Array) -> bool:
	match str(condition[0]):
		"count":
			return int(progress.get_noun_verb_count(condition[1], condition[2])) >= int(condition[3])
		"count_is":
			return int(progress.get_noun_verb_count(condition[1], condition[2])) == int(condition[3])
		"topic":
			return int(progress.get_topic_count(condition[1], condition[2])) >= int(condition[3])
		"topic_is":
			return int(progress.get_topic_count(condition[1], condition[2])) == int(condition[3])
		"flag":
			return bool(progress.get_flag(condition[1]))
		"item":
			return has_item.is_valid() and bool(has_item.call(condition[1]))
		"var_is":
			return int(progress.get_game_variable(condition[1])) == int(condition[2])
		"var_min":
			return int(progress.get_game_variable(condition[1])) >= int(condition[2])
		"visited":
			return int(progress.get_location_count(progress.get_ego(), condition[1])) > 0
		"any":
			for c in condition[1]:
				if holds(c):
					return true
			return false
		"all":
			for c in condition[1]:
				if not holds(c):
					return false
			return true
	push_warning("Unknown timeblock condition %s" % [condition])
	return false
