extends RefCounted
class_name GK3HintRules

# GK3HintRules — which driving-map locations the option bar's hint button
# flashes (gengine HintManager::ShowHint). Hints only exist on the driving map.
# GK3.exe hard-codes these rules per timeblock. Its string table holds the game
# variable names they read (TwoMenState, FiveMinTimer202p, UseCoordLER), but the
# rules themselves are gengine's reconstruction. In timeblocks not listed,
# nothing flashes.
#
# q: query callables
#   nv(noun, verb) -> int            noun/verb count
#   topic(noun, topic) -> int        topic count
#   var(name) -> int                 game variable
#   flag(name) -> bool
#   has_item(item) -> bool           the ego has it
#   actor_at(actor, location) -> bool
#   location_count(actor, location) -> int   visits this timeblock
#
# Returns the location codes in flash order (a code may repeat; flashing twice
# is harmless).

static func hint_locations(timeblock: String, q: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var tb := timeblock.to_upper()
	match tb:
		"102P", "104P":
			var still_to_do := false
			# 102P: follow Buthane and Wilkes from the Chateau de Blanchefort lot.
			if tb == "102P" and (_nv(q, "BUTHANE", "FOLLOW") == 0 or _nv(q, "WILKES", "FOLLOW") == 0):
				out.append("PLO")
			# 104P: meet Wilkes and spy on L'Homme Mort with the binoculars.
			if tb == "104P" and (_topic(q, "WILKES", "T_INTRODUCE") == 0 or _nv(q, "VIEW_OF_LHOMME_MORE", "BINOCULARS") == 0):
				out.append("PLO")
				still_to_do = true
			# Both: ask Larry about the Templars twice.
			if _topic(q, "LARRY", "T_TEMPLARS") < 2:
				out.append("LHE")
				still_to_do = true
			# Both: the train station (arrivals board or Marcie) and the taxi driver.
			var investigated_train := _nv(q, "ARRIVALS_IN_CU", "THINK") > 0 or _topic(q, "MARCIE", "T_TRAIN_FROM_NAPLES") > 0
			if not investigated_train or _nv(q, "TAXI_DRIVER", "WALLET") < 2:
				out.append("TR1")
				still_to_do = true
			# 104P, all done: back to Rennes-le-Chateau to end the timeblock.
			if tb == "104P" and not still_to_do:
				out.append("RLC")
		"106P":
			# Following Prince James' men.
			var state := _var(q, "TwoMenState")
			if state < 4:
				out.append("RLC")
			elif state == 4:
				out.append("PLO")
			elif state == 5:
				out.append("LHE")
			else:
				out.append("RLC")
		"202P":
			# First: confront Larry (FiveMinTimer202p reaches 6) and investigate the
			# Devil's Armchair (think about the knee prints twice).
			var first_part := false
			if _var(q, "FiveMinTimer202p") != 6:
				out.append("LHE")
				first_part = true
			if _nv(q, "KNEE_INDENTS", "THINK") < 2:
				out.append("ARM")
				first_part = true
			if not first_part:
				# Estelle drives around the map: follow her from the lot.
				if _call(q, "actor_at", ["ESTELLE", "MAP"], false):
					out.append("PLO")
				# Back to R25 to talk to Grace and Mosely.
				var done_talking := true
				if _topic(q, "GRACE_N_MOSE", "T_BOOK") < 2:
					out.append("RLC")
					done_talking = false
				if done_talking:
					# A wake-up call from Jean and a good fake ID (reporter, not NYT).
					var good_id: bool = _call(q, "has_item", ["FAKE_ID_REPORTER"], false) and not _call(q, "has_item", ["FAKE_ID_NYT_REP"], false)
					if _topic(q, "JEAN", "T_WAKEUPCALL") == 0 or not good_id:
						out.append("RLC")
					# Montreaux at the Chateau de Serres, then back to R25.
					if _topic(q, "MONTREAUX", "T_VITICULTURE") < 2:
						out.append("CSE")
					else:
						out.append("RLC")
		"202A":
			out.append("RLC" if _call(q, "has_item", ["BLOODLINE_MANUSCRIPT"], false) else "PLO")
		"307A":
			# The LSR puzzle all timeblock; L'Ermitage until the GPS is used there
			# and the clue note is picked up.
			out.append("RLC")
			if not _call(q, "flag", ["UseCoordLER"], false) or _nv(q, "CLUE_NOTE_1", "PICKUP") == 0:
				out.append("LER")
		"310A":
			var did_both := true
			if _topic(q, "LARRY", "T_MANUSCRIPT") == 0:
				out.append("LHE")
				did_both = false
			# Find Wilkes' body.
			if int(_call(q, "location_count", ["GABRIEL", "WDB"], 0)) == 0:
				out.append("LHM")
				did_both = false
			if did_both:
				out.append("RLC")
		"312P":
			out.append("RLC")
			if _nv(q, "CLUE_NOTE_2", "PICKUP") == 0:
				out.append("MCB")
			if _nv(q, "CLUE_NOTE_4", "PICKUP") == 0:
				out.append("BEC")
			var got_site_note := _nv(q, "CLUE_NOTE_3", "PICKUP") != 0
			if _call(q, "flag", ["MarkedTheSite"], false) and not got_site_note:
				out.append("TRE")
			if got_site_note:
				if not _call(q, "has_item", ["BINOCULARS"], false):
					out.append("WOD")
				if _nv(q, "VIEW_OF_ORANGE_ROCK", "BINOCULARS") == 0:
					out.append("PLO")
		"303P":
			var has_manuscript: bool = _call(q, "has_item", ["BLOODLINE_MANUSCRIPT"], false)
			var met_prince := int(_call(q, "location_count", ["GABRIEL", "BET"], 0)) > 0
			if not has_manuscript and not met_prince:
				out.append("BMB")
			if has_manuscript and not met_prince:
				out.append("RLC")
			if met_prince:
				out.append("CSE")
	return out

static func _call(q: Dictionary, key: String, args: Array, fallback: Variant) -> Variant:
	var f: Callable = q.get(key, Callable())
	return f.callv(args) if f.is_valid() else fallback

static func _nv(q: Dictionary, noun: String, verb: String) -> int:
	return int(_call(q, "nv", [noun, verb], 0))

static func _topic(q: Dictionary, noun: String, topic: String) -> int:
	return int(_call(q, "topic", [noun, topic], 0))

static func _var(q: Dictionary, name: String) -> int:
	return int(_call(q, "var", [name], 0))
