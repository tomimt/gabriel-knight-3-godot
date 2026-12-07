extends SceneTree

# Checks for scripts/save_manager.gd (file round trip, listing, slots) and the
# save-game state hooks: GameProgress/InventoryManager get_state/set_state and
# SheepVM blocked-thread persistence (gengine SheepVM::OnPersist: a thread
# restarts at the start of the wait block it was blocked in).
# Run with: godot --headless --path <project> --script res://tests/test_save_manager.gd

const TEST_DIR := "user://test_saves"

var _failures := 0
var _checks := 0
var captured: Array = []
var pending: Array[Callable] = []
var vm: SheepVM

const SIGS := {
	"capture": { "name": "Capture", "return_type": 0, "arg_types": [1] },
	"settimerseconds": { "name": "SetTimerSeconds", "return_type": 0, "arg_types": [2] },
}

func _init() -> void:
	GK3SaveManager.SAVE_DIR = TEST_DIR
	_clear_dir()
	_test_files()
	_test_progress_state()
	_test_inventory_state()
	_test_thread_persist()
	_clear_dir()
	print("save_manager tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _clear_dir() -> void:
	var dir := DirAccess.open(TEST_DIR)
	if dir == null:
		return
	for f in dir.get_files():
		DirAccess.remove_absolute(TEST_DIR.path_join(f))

func _test_files() -> void:
	_check(GK3SaveManager.list_saves().is_empty(), "no saves initially")
	_check(GK3SaveManager.next_save_path().get_file() == "save0000.gk3sav", "first slot is save0000")
	var img := Image.create(320, 200, false, Image.FORMAT_RGB8)
	img.fill(Color(1, 0, 0))
	var progress := { "location": "R25", "timeblock": "110A", "score": 12 }
	var header := GK3SaveManager.make_header("first", progress, img, false, 965)
	_check(header.location == "R25" and header.timeblock == "110A" and header.score == 12, "header fields")
	var state := { "progress": progress, "scene": { "ego": { "pos": Vector3(1, 2, 3), "heading": 90.0 } } }
	_check(GK3SaveManager.write(GK3SaveManager.next_save_path(), header, state), "write save0000")
	var thumb := GK3SaveManager.thumbnail_texture(GK3SaveManager.read_header(TEST_DIR.path_join("save0000.gk3sav")))
	_check(thumb != null and thumb.get_size() == Vector2(GK3SaveManager.THUMBNAIL_SIZE), "thumbnail 160x120")
	var back := GK3SaveManager.read_state(TEST_DIR.path_join("save0000.gk3sav"))
	_check(back.get("scene", {}).get("ego", {}).get("pos") == Vector3(1, 2, 3), "state round trip keeps Vector3")
	_check(GK3SaveManager.next_save_path().get_file() == "save0001.gk3sav", "next slot is save0001")
	var header2 := GK3SaveManager.make_header("second", progress, null)
	header2.unix_time = float(header.unix_time) + 10.0
	GK3SaveManager.write(GK3SaveManager.next_save_path(), header2, state)
	GK3SaveManager.write(GK3SaveManager.quick_save_path(), GK3SaveManager.make_header("(Quick Save)", progress, null, true), state)
	var saves := GK3SaveManager.list_saves()
	_check(saves.size() == 3, "three saves listed")
	_check(saves.size() == 3 and saves[0].header.description == "second", "newest first")
	_check(GK3SaveManager.thumbnail_texture(header2) == null, "no thumbnail without screenshot")
	# Junk files are ignored.
	var f := FileAccess.open(TEST_DIR.path_join("junk.gk3sav"), FileAccess.WRITE)
	f.store_string("not a save")
	f.close()
	_check(GK3SaveManager.list_saves().size() == 3, "junk file ignored")
	_check(GK3SaveManager.read_state(TEST_DIR.path_join("missing.gk3sav")).is_empty(), "missing file -> empty state")
	GK3SaveManager.delete_save(TEST_DIR.path_join("save0000.gk3sav"))
	_check(GK3SaveManager.list_saves().size() == 2, "delete removes save")

func _test_progress_state() -> void:
	var p: Node = load("res://scripts/game_progress.gd").new()
	p.set_timeblock("110A")
	p.set_location("R25")
	p.set_flag("TestFlag")
	p.inc_noun_verb_count("DRESSER", "OPEN")
	var state: Dictionary = p.get_state()
	var q: Node = load("res://scripts/game_progress.gd").new()
	q.set_state(state)
	_check(q.get_flag("testflag"), "flag restored (case-insensitive)")
	_check(str(q.get_timeblock()).to_upper() == "110A", "timeblock restored")
	_check(str(q.get_location()).to_upper() == "R25", "location restored")
	_check(int(q.get_noun_verb_count("DRESSER", "OPEN")) == 1, "noun/verb count restored")
	state.flags.clear()
	_check(q.get_flag("testflag"), "set_state copies (no aliasing)")
	p.free()
	q.free()

func _test_inventory_state() -> void:
	var inv: Node = load("res://scripts/inventory_manager.gd").new()
	inv.add_item_for("GABRIEL", "WALLET")
	var state: Dictionary = inv.get_state()
	var inv2: Node = load("res://scripts/inventory_manager.gd").new()
	inv2.set_state(state)
	_check(inv2.has_item_for("GABRIEL", "WALLET"), "inventory item restored")
	inv.free()
	inv2.free()

func _fresh_vm() -> void:
	vm = SheepVM.new()
	captured.clear()
	pending.clear()
	vm.register_sys_func("Capture", func(v: int) -> void: captured.append(v))
	vm.register_sys_func("SetTimerSeconds", func(_s: float) -> void:
		var done := vm.add_wait()
		if done.is_valid():
			pending.append(done), true)

func _test_thread_persist() -> void:
	_fresh_vm()
	var src := "symbols { int n$ = 5; } code { Main$() { Capture(1); n$ = 7; wait SetTimerSeconds(1); Capture(n$); } }"
	var c := SheepCompiler.new(SIGS)
	var s := c.compile(src, "SAVETEST")
	_check(s != null, "compile test script")
	if s == null:
		return
	vm.execute(s, "Main$")
	_check(captured == [1], "ran up to the wait")
	var threads := vm.get_persist_threads()
	_check(threads.size() == 1, "one blocked thread persisted")
	if threads.size() != 1:
		return
	_check(threads[0].source_text == src, "source text saved for runtime scripts")
	_check(threads[0].function_name.to_lower() == "main$" or threads[0].function_name.to_lower() == "main", "function name saved")
	threads = bytes_to_var(var_to_bytes(threads))
	# "Load": a fresh VM restarts the wait block, which waits again.
	_fresh_vm()
	var restored := vm.restore_threads(threads, func(_name: String, source: String) -> SheepScript:
		return SheepCompiler.new(SIGS).compile(source, "SAVETEST"))
	_check(restored == 1, "one thread restored")
	_check(captured.is_empty(), "restored thread doesn't re-run code before the wait")
	_check(vm.is_any_thread_running(), "restored thread is waiting")
	_check(pending.size() == 1, "wait re-issued")
	for done in pending.duplicate():
		done.call()
	_check(captured == [7], "continues after the wait with the saved variable")
	_check(not vm.is_any_thread_running(), "thread finished")
	vm.stop_all()
	_fresh_vm()
	vm.execute(s, "Main$")
	vm.stop_all()
	_check(not vm.is_any_thread_running(), "stop_all clears threads")
	_check(vm.get_persist_threads().is_empty(), "nothing to persist after stop_all")
