extends RefCounted
class_name GK3GasScript

# GK3GasScript — a .GAS "G-Engine Auto Script" (gengine GAS::Load): a small
# line-based program that plays fidget animations. Tokens split on spaces,
# commas and parentheses; commands (case-insensitive):
#   ANIM a [moving] [chance]        play anim (chance %: skipped otherwise)
#   ONEOF a [moving] [chance]       consecutive ONEOFs form one random pick
#   WAIT min [max] [.. chance]      wait seconds
#   LABEL x / GOTO x / LOOP         jumps (LOOP = goto node 0)
#   SET v n / INC v / DEC v / IF v (=|<|>) n label    variables A..Z
#   WALKTO pos | WALKTO x y z / CHOOSEWALK p1 p2 ...
#   USE|USES|USETALK IPOS pos [anim] | CLEANUP a b | NEWIDLE gas | CLEARFLAG f
#   NEWIDLE gas                     switch to another script
#   WHENNEAR / WHENNOLONGERNEAR noun dist label [other_noun]
#   DLG yak / LOCATION loc
# Nodes are dictionaries with "type"; jump targets are resolved node indices.

var name := ""
var nodes := []


static func parse(text: String, asset_name := "") -> GK3GasScript:
	var gas := GK3GasScript.new()
	gas.name = asset_name
	var labels := {}
	var pending := []    # [node, label] needing an index
	var one_of: Dictionary = {}
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("//"):
			continue
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment)
		var tokens := _tokenize(line)
		if tokens.is_empty():
			continue
		var command := tokens[0].to_upper()
		var args := tokens.slice(1)
		if command != "ONEOF":
			one_of = {}
		match command:
			"ANIM":
				if args.is_empty():
					continue
				gas.nodes.append(_anim_node(args))
			"ONEOF":
				if args.is_empty():
					continue
				if one_of.is_empty():
					one_of = { "type": "oneof", "anims": [] }
					gas.nodes.append(one_of)
				one_of.anims.append(_anim_node(args))
			"WAIT":
				if args.is_empty():
					continue
				var mn := args[0].to_float()
				var mx := maxf(mn, args[1].to_float()) if args.size() > 1 else mn
				var chance := args[args.size() - 1].to_int() if args.size() > 2 else 100
				gas.nodes.append({ "type": "wait", "min": mn, "max": mx, "random": chance })
			"LABEL":
				if not args.is_empty():
					labels[args[0].to_upper()] = gas.nodes.size()
			"GOTO":
				if args.is_empty():
					continue
				var node := { "type": "goto", "index": 0 }
				gas.nodes.append(node)
				pending.append([node, args[0]])
			"LOOP":
				gas.nodes.append({ "type": "goto", "index": 0 })
			"SET":
				if args.size() >= 2:
					gas.nodes.append({ "type": "set", "var": args[0].substr(0, 1).to_upper(), "value": args[1].to_int() })
			"INC", "DEC":
				if not args.is_empty():
					gas.nodes.append({ "type": command.to_lower(), "var": args[0].substr(0, 1).to_upper() })
			"IF":
				if args.size() < 4 or not args[1].substr(0, 1) in ["=", "<", ">"]:
					continue
				var node := { "type": "if", "var": args[0].substr(0, 1).to_upper(), "op": args[1].substr(0, 1), "value": args[2].to_int(), "index": 0 }
				gas.nodes.append(node)
				pending.append([node, args[3]])
			"WALKTO":
				if args.is_empty():
					continue
				if args.size() >= 3:
					gas.nodes.append({ "type": "walkto", "position_name": "", "position": Vector3(args[0].to_float(), args[1].to_float(), args[2].to_float()) })
				else:
					gas.nodes.append({ "type": "walkto", "position_name": args[0], "position": Vector3.ZERO })
			"CHOOSEWALK":
				gas.nodes.append({ "type": "choosewalk", "positions": Array(args) })
			"USE", "USES", "USETALK":
				if args.is_empty():
					continue
				var for_talk := command.length() > 4
				match args[0].to_upper():
					"IPOS":
						if args.size() >= 2:
							gas.nodes.append({ "type": "use_ipos", "position_name": args[1], "anim": args[2] if args.size() > 2 else "", "for_talk": for_talk })
					"CLEANUP":
						if args.size() >= 3:
							gas.nodes.append({ "type": "use_cleanup", "needing": args[1], "doing": args[2], "for_talk": for_talk })
					"NEWIDLE":
						if args.size() >= 2:
							gas.nodes.append({ "type": "use_newidle", "gas": args[1], "for_talk": for_talk })
					"CLEARFLAG":
						if args.size() >= 2:
							gas.nodes.append({ "type": "use_clearflag", "flag": args[1], "for_talk": for_talk })
			"NEWIDLE":
				if not args.is_empty():
					gas.nodes.append({ "type": "newidle", "gas": args[0] })
			"WHENNEAR", "WHENNOLONGERNEAR":
				if args.size() < 3:
					continue
				var node := { "type": "whennear", "not_near": command.length() > 8, "noun": args[0], "distance": args[1].to_float(), "other_noun": args[3] if args.size() > 3 else "", "index": 0 }
				gas.nodes.append(node)
				pending.append([node, args[2]])
			"DLG":
				if not args.is_empty():
					gas.nodes.append({ "type": "dialogue", "yak": args[0] })
			"LOCATION":
				if not args.is_empty():
					gas.nodes.append({ "type": "location", "location": args[0] })
			"LOOKAT":
				# GK3.exe FUN_0042c09f / FUN_0042e7f9: LOOKAT <target> [<components> = "E"]
				# [<seconds> = 2] (a spec containing "AB" is reported as an error, error 11).
				if not args.is_empty():
					gas.nodes.append({ "type": "lookat", "target": args[0],
						"components": args[1] if args.size() > 1 else "E",
						"seconds": args[2].to_float() if args.size() > 2 else 2.0 })
			"STOPLOOKAT":
				gas.nodes.append({ "type": "stoplookat" })    # FUN_0042ea4c (unused by the shipped GAS)
			"WHENINVIEW", "SETMOOD", "CLEARMOOD", "RESETIPOS", "GLANCE", "TURNHEAD", "EXPRESSION":
				pass  # used by a few scripts; unimplemented in gengine as well
			_:
				push_warning("GK3GasScript: unrecognized command '%s' in %s" % [line, asset_name])
	for entry: Array in pending:
		var label := String(entry[1]).to_upper()
		if labels.has(label):
			entry[0].index = labels[label]
	return gas

static func _tokenize(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	var current := ""
	for c in line:
		if c == " " or c == "," or c == "(" or c == ")" or c == "\t":
			if current != "":
				out.append(current)
				current = ""
		else:
			current += c
	if current != "":
		out.append(current)
	return out

static func _anim_node(args: PackedStringArray) -> Dictionary:
	return {
		"type": "anim", "anim": args[0],
		"moving": args.size() > 1 and _to_bool(args[1]),
		"random": args[2].to_int() if args.size() > 2 else 100,
	}

static func _to_bool(text: String) -> bool:
	var t := text.strip_edges().to_lower()
	return t == "true" or t == "1" or t == "yes" or t == "on"
