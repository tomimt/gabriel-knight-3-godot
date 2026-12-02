extends RefCounted
class_name GK3VerbManager

# GK3VerbManager — VERBS.TXT: which keywords are verbs, inventory items or topics,
# and the icon textures for each (gengine VerbManager::Init).
# Line format: KEYWORD, up=, down=, hover=, disable=, cursor=, type=Normal/Inventory/Topic
# Only lines with at least one texture/cursor are kept (CLICK has none, so it is
# not a verb). Lookups are case-insensitive; unknown keywords get the QUESTION icon.

const KIND_VERB := "verb"
const KIND_INVENTORY := "inventory"
const KIND_TOPIC := "topic"

var _verbs := {}        # upper keyword -> icon { up, down, hover, disable, cursor }
var _inventory := {}
var _topics := {}
var default_icon := {}


func parse(text: String) -> void:
	_verbs.clear()
	_inventory.clear()
	_topics.clear()
	default_icon = {}
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line.is_empty() or line.begins_with("["):
			continue
		var parts := line.split(",")
		var keyword := parts[0].strip_edges().to_upper()
		if keyword.is_empty():
			continue
		var icon := {}
		var target := _verbs
		for i in range(1, parts.size()):
			var pair := parts[i].split("=", true, 1)
			if pair.size() != 2:
				continue
			var key := pair[0].strip_edges().to_lower()
			var value := pair[1].strip_edges()
			if key in ["up", "down", "hover", "disable", "cursor"]:
				icon[key] = value
			elif key == "type":
				var type := value.to_lower()
				if type == "inventory":
					target = _inventory
				elif type == "topic" or type == "recurringtopic":
					target = _topics
		if icon.is_empty():
			continue
		if keyword == "QUESTION":
			default_icon = icon
		target[keyword] = icon

func is_verb(word: String) -> bool:
	return _verbs.has(word.to_upper())

func is_inventory_item(word: String) -> bool:
	return _inventory.has(word.to_upper())

func is_topic(word: String) -> bool:
	return _topics.has(word.to_upper())

func get_verb_icon(verb: String) -> Dictionary:
	return _verbs.get(verb.to_upper(), default_icon)

func get_inventory_icon(item: String) -> Dictionary:
	return _inventory.get(item.to_upper(), default_icon)

func get_topic_icon(topic: String) -> Dictionary:
	return _topics.get(topic.to_upper(), default_icon)

func get_counts() -> Dictionary:
	return { KIND_VERB: _verbs.size(), KIND_INVENTORY: _inventory.size(), KIND_TOPIC: _topics.size() }
