extends SceneTree

# Checks config/hints.cfg against the real game: it parses, every score label is
# one of GK3.exe's score events, and every when=/done= condition compiles as
# Sheep, and every score event has a step. Needs the GOG install at DataDir.
# Run with: godot --headless --path <project> --script res://tests/test_hints_real.gd

var checks := 0
var failures := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	var book := GK3HintBook.new()
	var text := FileAccess.get_file_as_string("res://config/hints.cfg")
	check(text != "", "hints.cfg exists")
	check(book.load_text(text), "hints.cfg parses cleanly (%s)" % "; ".join(book.errors))
	check(book.entries.size() > 0, "has steps")
	var data_dir := str(GK3Paths.resolve().get("data_dir", ""))
	var exe := GK3ExeTables.exe_path_for_data_dir(data_dir)
	var table := GK3ExeTables.load_score_table(exe)
	check(table.size() > 300, "GK3.exe score table loaded (%d)" % table.size())
	var unknown := book.unknown_score_events(table)
	check(unknown.is_empty(), "every score label exists (unknown: %s)" % [unknown])
	# Every score event has a step, except alternate outcomes: getting caught in
	# the Serres attic (the cellar doors then open) and the two DIN303P endings
	# for the manuscript prints (set by Sidney matches made earlier).
	var not_hinted := ["e_212p_cse_open_cellar_doors", "e_303p_din_manuscript_no_prints",
		"e_303p_din_manuscript_prints", "e_303p_din_seen_buchellis_collar_and_stub"]
	var covered := {}
	for e in book.entries:
		for label in e.scores:
			covered[label] = true
	var missing := PackedStringArray()
	for label in table:
		if not covered.has(label) and not not_hinted.has(label):
			missing.append(label)
	check(missing.is_empty(), "every score event has a step (missing: %s)" % [missing])
	var compiler := SheepCompiler.new(GK3ExeTables.load_sysfunc_signatures(exe))
	var bad := PackedStringArray()
	var seen := {}
	for e in book.entries:
		for key in ["when", "done"]:
			var cond := str(e[key])
			if cond == "" or seen.has(cond):
				continue
			seen[cond] = true
			if compiler.compile_condition(cond, "hint %s" % e.id) == null:
				bad.append("%s %s: %s" % [e.id, key, "; ".join(compiler.errors)])
	check(bad.is_empty(), "every condition compiles (%s)" % [bad])
	var ids := {}
	var dupes := PackedStringArray()
	for e in book.entries:
		if ids.has(str(e.id).to_lower()):
			dupes.append(str(e.id))
		ids[str(e.id).to_lower()] = true
	check(dupes.is_empty(), "no duplicate steps (%s)" % [dupes])
	print("hints_real tests: %d checks, %d failures" % [checks, failures])
	quit(failures)
