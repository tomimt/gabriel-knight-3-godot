extends SceneTree

# Standalone checks for scripts/verb_manager.gd, scripts/action_bar.gd and
# GK3ActionManager.get_actions with synthetic VERBS.TXT/NVC text.
# Run with: godot --headless --path <project> --script res://tests/test_action_bar.gd

var _failures := 0
var _checks := 0

const VERBS_TXT := """[VERBS]
//VERB, cursor=???, up=???, down=???, hover=???, disable=???, type=Normal/Inventory/Topic
CANCEL, up=i_cancel_std, down=i_cancel_dwn, hover=i_cancel_hov, type=Normal
CLICK, type=Normal
LOOK, up=i_look_std, down=i_look_dwn, hover=i_look_hov, type=Normal
OPEN, up=i_open_std, type=Normal
PICKUP, cursor=c_grab, up=i_grab_std, type=Normal
INSPECT, up=i_inspect_std, disable=i_inspect_dis, type=Normal
TALK, up=i_talk_std, type=Normal
Z_CHAT, up=i_chat_std, type=Normal
QUESTION, up=i_dontno_std, down=i_dontno_dwn, type=Normal
CANDY, up=i_candy_std, type=Inventory
T_WEATHER, up=i_weather_std, type=Topic
T_AGAIN, up=i_again_std, type=RecurringTopic
"""

const NVC := """
BED, LOOK, ALL, script={SetFlag("looked")}
BED, OPEN, ALL
BED, CLICK, ALL
ANY_OBJECT, LOOK, ALL, script={SetFlag("generic")}
ANY_OBJECT, PICKUP, ALL
EMILIO, TALK, ALL
EMILIO, Z_CHAT, ALL
EMILIO, T_WEATHER, ALL
BRIDGE_PLAYERS, OPEN, ALL
LSR, LOOK, ALL
"""

const SIGS := {
	"setflag": { "name": "SetFlag", "return_type": 0, "arg_types": [3] },
	"inspectobject": { "name": "InspectObject", "return_type": 0, "arg_types": [] },
	"uninspect": { "name": "Uninspect", "return_type": 0, "arg_types": [] },
}

func _init() -> void:
	_run()
	print("action_bar tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _verbs_of(actions: Array) -> Array:
	var out := []
	for a: Dictionary in actions:
		out.append(String(a.verb).to_upper())
	out.sort()
	return out

func _run() -> void:
	var vm := GK3VerbManager.new()
	vm.parse(VERBS_TXT)
	_check(vm.is_verb("look") and vm.is_verb("CANCEL"), "normal verbs recognized (case-insensitive)")
	_check(not vm.is_verb("CLICK"), "keywords without textures are dropped (gengine VerbManager)")
	_check(vm.is_inventory_item("candy") and not vm.is_verb("CANDY"), "inventory items go to their own map")
	_check(vm.is_topic("T_WEATHER") and vm.is_topic("t_again"), "Topic and RecurringTopic are topics")
	_check(vm.get_verb_icon("LOOK").get("up", "") == "i_look_std" and vm.get_verb_icon("LOOK").get("hover", "") == "i_look_hov", "icon textures parsed")
	_check(vm.get_verb_icon("PICKUP").get("cursor", "") == "c_grab", "cursor parsed")
	_check(vm.get_verb_icon("NOPE").get("up", "") == "i_dontno_std", "unknown verb gets the QUESTION icon")
	_check(vm.get_counts() == { "verb": 8, "inventory": 1, "topic": 2 }, "counts")

	# get_actions: ANY_OBJECT merged under the noun's own, group nouns, TALK hides Z_CHAT.
	var gp: Node = load("res://scripts/game_progress.gd").new()
	var inv: Node = load("res://scripts/inventory_manager.gd").new()
	var api := SheepAPI.new(gp, inv)
	gp.set_timeblock("110A")
	var am := GK3ActionManager.new(api, SheepCompiler.new(SIGS), func(n: String) -> String: return NVC if n == "R25_ALL.NVC" else "")
	am.is_verb = vm.is_verb
	am.is_topic = vm.is_topic
	am.add_action_set("R25_ALL.NVC")
	var bed := am.get_actions("BED")
	_check(_verbs_of(bed) == ["LOOK", "OPEN", "PICKUP"], "BED: own verbs + ANY_OBJECT PICKUP, CLICK isn't a bar verb (got %s)" % [_verbs_of(bed)])
	for a: Dictionary in bed:
		if String(a.verb).to_upper() == "LOOK":
			_check(String(a.noun).to_upper() == "BED", "the noun's own LOOK overrides ANY_OBJECT's")
	_check(_verbs_of(am.get_actions("EMILIO")) == ["LOOK", "OPEN", "PICKUP", "TALK"], "EMILIO: TALK hides Z_CHAT, topics excluded, BRIDGE_PLAYERS OPEN included")
	_check(_verbs_of(am.get_actions("EMILIO", GK3ActionManager.VERB_KIND_TOPIC)) == ["T_WEATHER"], "topic kind lists topics only")
	_check(_verbs_of(am.get_actions("LSR_VIRGO")) == ["LOOK", "PICKUP"], "LSR_* nouns also get LSR actions")
	_check(GK3ActionManager.group_nouns_for("buchelli") == PackedStringArray(["WILKES_N_BUCHELLI", "BUTHANE_MOSE_BUCHELLI", "BRIDGE_PLAYERS"]), "group nouns in gengine order")
	_check(am.get_verbs_for_noun("BED").size() == 3, "get_verbs_for_noun follows get_actions")

	# Button order: [INSPECT][verbs A-Z][inventory item][CANCEL].
	var acts := [{ "verb": "OPEN" }, { "verb": "LOOK" }, { "verb": "INSPECT" }, { "verb": "PICKUP" }]
	var entries := GK3ActionBar.build_entries(acts, "BED")
	var order := []
	for e: Dictionary in entries:
		order.append(e.verb)
	_check(order == ["INSPECT", "LOOK", "OPEN", "PICKUP", "CANCEL"], "INSPECT first, A-Z, CANCEL last (got %s)" % [order])
	_check(entries[-1].kind == GK3ActionBar.KIND_CANCEL and (entries[-1].action as Dictionary).is_empty(), "default cancel has no action")

	entries = GK3ActionBar.build_entries(acts, "BED", true)
	order = []
	for e: Dictionary in entries:
		order.append(e.verb)
	_check(not order.has("PICKUP"), "PICKUP hidden while the inventory is showing")

	var custom_cancel := { "verb": "CANCEL", "case": "ALL" }
	entries = GK3ActionBar.build_entries([{ "verb": "LOOK" }, custom_cancel], "MOSELY", false, "candy", { "verb": "CANDY" })
	_check(entries.size() == 3 and entries[1].kind == GK3ActionBar.KIND_INVENTORY and entries[1].verb == "CANDY", "active inventory item before CANCEL")
	_check(entries[2].action == custom_cancel, "a custom NVC CANCEL action drives the cancel button")
	_check(GK3ActionBar.build_entries([{ "verb": "LOOK" }], "CANDY", false, "CANDY").size() == 2, "no inventory button for the item itself")
	entries = GK3ActionBar.build_entries([], "DOOR", false, "PREPARATION_H_TUBE")
	_check(entries[0].verb == "PREPARATION_H", "inventory verb overrides (gengine hard-coded map)")

	var no_cancel := GK3ActionBar.build_entries([{ "verb": "LOOK" }, { "verb": "CANCEL", "case": "ALL" }], "BED", false, "", {}, false)
	_check(no_cancel.size() == 1 and no_cancel[0].verb == "LOOK", "StopVerbCancel: no CANCEL button (custom CANCEL hidden too)")

	# INSPECT / INSPECT_UNDO (gengine Scene::Interact).
	var plain := GK3ActionBar.build_entries([{ "verb": "LOOK" }], "BED")
	var with_i := GK3ActionBar.with_inspect(plain, false)
	_check(with_i.size() == 3 and with_i[0].verb == "INSPECT" and with_i[0].kind == GK3ActionBar.KIND_INSPECT, "INSPECT added in front")
	var undo := GK3ActionBar.with_inspect(plain, true)
	_check(undo[0].verb == "INSPECT_UNDO" and undo.size() == 3, "INSPECT_UNDO while inspecting this noun")
	var nvc_inspect := GK3ActionBar.build_entries([{ "verb": "INSPECT", "case": "ALL" }, { "verb": "LOOK" }], "BED")
	var kept := GK3ActionBar.with_inspect(nvc_inspect, false)
	_check(kept.size() == 3 and kept[0].kind == GK3ActionBar.KIND_ACTION, "an NVC INSPECT is kept, not duplicated")
	var swapped := GK3ActionBar.with_inspect(nvc_inspect, true)
	_check(swapped[0].verb == "INSPECT_UNDO" and swapped.filter(func(e: Dictionary) -> bool: return e.verb == "INSPECT").is_empty(), "never INSPECT and INSPECT_UNDO together")
	_check(GK3ActionBar.with_inspect(GK3ActionBar.build_entries([], "WALL"), false).size() == 2, "an object without actions still gets INSPECT + CANCEL")

	# Custom actions + inspect sysfuncs wait for the camera.
	var inspect_calls := []
	var pending := []
	api.inspect_requested.connect(func(noun: String, camera: String, done: Callable) -> void:
		inspect_calls.append([noun, camera])
		pending.append(done))
	api.uninspect_requested.connect(func(done: Callable) -> void:
		inspect_calls.append(["<un>", ""])
		pending.append(done))
	var finished := []
	_check(am.execute_custom_action("BED", "INSPECT", "ALL", "wait InspectObject()", func(a: Dictionary) -> void: finished.append(a.verb)), "custom action starts")
	_check(inspect_calls == [["", ""]] and am.is_action_playing() and finished.is_empty(), "InspectObject asks for the active object and the action waits")
	(pending.pop_back() as Callable).call()
	_check(finished == ["INSPECT"] and not am.is_action_playing(), "glide finished -> action finished")
	am.execute_custom_action("BED", "INSPECT_UNDO", "ALL", "wait UnInspect()")
	_check(inspect_calls.back() == ["<un>", ""] and am.is_action_playing(), "UnInspect (any case) waits for the glide back")
	(pending.pop_back() as Callable).call()
	_check(not am.is_action_playing(), "uninspect finished")

	# The bar UI: buttons in order, blocker click cancels.
	var bar := GK3ActionBar.new()
	root.add_child(bar)
	var chosen := []
	var canceled := [0]
	bar.entry_chosen.connect(func(e: Dictionary) -> void: chosen.append(e.verb))
	bar.canceled.connect(func() -> void: canceled[0] += 1)
	var shown := GK3ActionBar.build_entries([{ "verb": "LOOK" }, { "verb": "OPEN" }], "BED")
	bar.show_entries(shown, [vm.get_verb_icon("LOOK"), vm.get_verb_icon("OPEN"), vm.get_verb_icon("CANCEL")], Vector2(100, 100))
	var holder := bar.get_node("Buttons")
	_check(bar.is_showing() and holder.get_child_count() == 3, "one button per entry")
	_check(holder.get_child(0).name == "LOOK" and holder.get_child(2).name == "CANCEL", "buttons in entry order")
	(holder.get_child(1) as BaseButton).pressed.emit()
	_check(chosen == ["OPEN"] and not bar.is_showing(), "pressing a verb hides the bar and reports it")
	bar.show_entries(shown, [], Vector2(100, 100))
	(bar.get_node("Buttons").get_child(2) as BaseButton).pressed.emit()
	_check(canceled[0] == 1 and chosen.size() == 1, "default CANCEL cancels")
	bar.show_entries(shown, [], Vector2(100, 100))
	var first_pos: Vector2 = (bar.get_node("Buttons") as Control).position
	bar.show_entries(shown, [])
	_check((bar.get_node("Buttons") as Control).position == first_pos, "topic bars (no position) reappear where the last bar was")
	bar.allow_dismiss = false
	bar.dismiss()
	_check(bar.is_showing(), "SetVerbModal: a modal bar can't be dismissed")
	bar.allow_dismiss = true
	bar.dismiss()
	_check(canceled[0] == 2 and not bar.is_showing(), "dismiss (click outside / key) cancels")
	bar.free()
	api.free()
	gp.free()
	inv.free()
