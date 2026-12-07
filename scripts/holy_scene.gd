class_name GK3HolyScene
extends GK3CustomScene

# TE6 "custom=Holy": the demon fight (GK3.exe HolyScene, vtable 0x67b4d4). The
# fight itself is Sheep (TE6.SHP Fight_Background and friends, run by game
# timers). The class only adds two things:
#
#   FUN_004b625d  scene load (+0x104): the base load, then Asmodeus (noun 0x4f)
#                 gets floor mode 5 (actor +0x64 -> +0x2e4). FUN_00417e56 skips the
#                 per-frame floor snap in that mode, so he keeps the height of his
#                 positions (demon_1..5 sit at y = 21).
#   FUN_004b62b4  click hook (+0x110): te6_floor sets flag 0x26
#                 (Te6ClickedOnFloor; Fight_Background polls it to make Gabriel
#                 back away) and is handled, so the ego doesn't walk. "dem",
#                 te6_tomblid and te6_sarc_walls go on to the verb bar. Anything
#                 else plays StartDialogue("1SERM44V51",1).
#   FUN_004b6360  scene functions: the base handler (runs the callback).
#   FUN_004b6358  hover (+0x114): returns 0 (base cursors).

const DEMON := "ASMODEUS"

# Hooks (besides GK3CustomScene's).
var set_flag := Callable()               # (name: String, on: bool) -> void
var set_actor_floor_snap := Callable()   # (noun: String, snap: bool) -> void

func scene_loaded() -> void:
	if set_actor_floor_snap.is_valid():
		set_actor_floor_snap.call(DEMON, false)

func on_click(object_name: String) -> bool:
	var name := object_name.to_lower()
	# The port calls the hook for clicks on nothing too; the exe only for hits.
	if name == "":
		return false
	if name == "te6_floor":
		if set_flag.is_valid():
			set_flag.call("Te6ClickedOnFloor", true)
		return true
	if name in ["dem", "te6_tomblid", "te6_sarc_walls"]:
		return false
	_sheep("StartDialogue(\"1SERM44V51\",1);")
	return true

func close() -> void:
	if set_actor_floor_snap.is_valid():
		set_actor_floor_snap.call(DEMON, true)
