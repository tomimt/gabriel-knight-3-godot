extends SceneTree
# Opens a location/timeblock directly for playtesting. Not a test.
#   godot --path . --script res://tests/_play.gd -- CS2 212P
func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var location := args[0].to_upper() if args.size() > 0 else "CHU"
	var timeblock := args[1].to_upper() if args.size() > 1 else "205P"
	var scene: Node = (load("res://scenes/interpreter.tscn") as PackedScene).instantiate()
	scene.set("start_location", location)
	scene.set("start_timeblock", timeblock)
	root.add_child.call_deferred(scene)
	var gp := root.get_node_or_null("GameProgress")
	if gp != null:
		gp.set_timeblock(timeblock)
