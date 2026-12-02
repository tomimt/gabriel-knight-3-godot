extends RefCounted
class_name GK3FidgetController

# GK3FidgetController — an actor's idle/talk/listen fidget slots and the GAS
# player running the active one (gengine GKActor StartFidget / StopFidget /
# Set*Fidget / CheckUpdateActiveFidget). Props use it with only the idle slot
# (gengine GKProp: SIF gas=, StartPropFidget/StopPropFidget).

const IDLE := "idle"
const TALK := "talk"
const LISTEN := "listen"
const NONE := ""

var noun := ""
var player: GK3GasPlayer
var load_gas := Callable()    # name -> GK3GasScript (or null)
var slots := { IDLE: "", TALK: "", LISTEN: "" }
var active := NONE
# True when a scripted (non-GAS) anim stopped the fidget; the interpreter
# restarts idle fidgets for these once the action is over.
var stopped_by_script := false


func set_slot(type: String, gas_name: String) -> void:
	slots[type] = gas_name
	# gengine CheckUpdateActiveFidget: changing the active slot replays it.
	if active == type:
		if gas_name == "":
			stop()
		else:
			player.play(_load(gas_name))

func start(type: String) -> void:
	if type == NONE:
		stop()
		return
	if type == active and player.is_playing():
		return
	var gas := _load(str(slots.get(type, "")))
	if gas == null:
		return
	stopped_by_script = false
	active = type
	player.play(gas)

func stop(done := Callable()) -> void:
	active = NONE
	player.stop(done)

func _load(gas_name: String) -> GK3GasScript:
	if gas_name == "" or not load_gas.is_valid():
		return null
	return load_gas.call(gas_name)
