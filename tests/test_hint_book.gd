extends SceneTree

# Checks for scripts/hint_book.gd (GK3HintBook) and scripts/hint_panel.gd
# (GK3HintPanel): parsing, relevance (timeblock, ego, score, done/when, the
# current location first) and the tiered reveal. Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_hint_book.gd

var checks := 0
var failures := 0

const TEXT := """
[e_110a_a]
timeblock="110A"
ego="Gabriel"
location="R25"
hint1="vague a"
hint2="direct a"
hint3="solution a"

[e_110a_b]
timeblock="110A, 112P"
location="LBY"
when="WHEN_B"
hint1="vague b"
hint2="direct b"
hint3="solution b"

[custom_c]
timeblock="110A"
done="DONE_C"
hint1="only one tier"

[e_110a_grace]
timeblock="110A"
ego="Grace"
hint1="g"

[both_d]
timeblock="210A"
score="e_210a_x, E_210A_Y"
hint1="two events"

[broken_no_done]
timeblock="110A"
hint1="never done"

[broken_no_hint]
timeblock="110A"
"""

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_book()
	_test_panel()
	print("hint_book tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _ids(steps: Array) -> Array:
	return steps.map(func(e: Dictionary) -> String: return str(e.id))

func _test_book() -> void:
	var book := GK3HintBook.new()
	check(not book.load_text(TEXT), "broken sections are reported")
	check(book.errors.size() == 2, "two errors (no done, no hint) (got %s)" % [book.errors])
	check(book.entries.size() == 5, "five usable steps")
	var scored := {}
	var conds := { "{WHEN_B}": true, "{DONE_C}": false }
	var q := {
		"scored": func(label: String) -> bool: return scored.has(label.to_lower()),
		"condition": func(text: String) -> bool: return bool(conds.get(text, false)),
	}
	check(_ids(book.relevant("110A", "Gabriel", "", q)) == ["e_110a_a", "e_110a_b", "custom_c"], "play order, other ego left out")
	check(_ids(book.relevant("110a", "GABRIEL", "lby", q)) == ["e_110a_b", "e_110a_a", "custom_c"], "steps here first; case-insensitive")
	check(_ids(book.relevant("112P", "Gabriel", "", q)) == ["e_110a_b"], "a step in two timeblocks")
	check(_ids(book.relevant("110A", "Grace", "", q)) == ["e_110a_b", "custom_c", "e_110a_grace"], "ego filter")
	scored["e_110a_a"] = true
	check(not _ids(book.relevant("110A", "Gabriel", "", q)).has("e_110a_a"), "scored step disappears")
	conds["{WHEN_B}"] = false
	check(not _ids(book.relevant("110A", "Gabriel", "", q)).has("e_110a_b"), "when= hides a step")
	conds["{DONE_C}"] = true
	check(book.relevant("110A", "Gabriel", "", q).is_empty(), "done= finishes a step")
	check(_ids(book.relevant("210A", "Gabriel", "", q)) == ["both_d"], "multi-event step open")
	scored["e_210a_x"] = true
	check(_ids(book.relevant("210A", "Gabriel", "", q)) == ["both_d"], "still open with one of two events")
	scored["e_210a_y"] = true
	check(book.relevant("210A", "Gabriel", "", q).is_empty(), "done once every event is scored")
	check(str(book.entries[1].when) == "{WHEN_B}", "conditions are wrapped in braces for the Sheep compiler")
	check(book.unknown_score_events({ "e_110a_a": 2, "e_110a_b": 2 }) == PackedStringArray(["e_110a_grace", "e_210a_x", "e_210a_y"]), "unknown score labels")

func _test_panel() -> void:
	var book := GK3HintBook.new()
	book.load_text(TEXT)
	var panel := GK3HintPanel.new()
	get_root().add_child(panel)
	var tiers := {}
	panel.tiers = tiers
	var steps := [book.entries[0], book.entries[2]]
	panel.open(steps)
	check(panel.is_showing() and panel.current_id() == "e_110a_a" and panel.revealed() == 1, "opens on the first step, first hint")
	check(panel.current_text() == "vague a", "only the vague hint at first (got %s)" % panel.current_text())
	panel.show_more()
	check(panel.revealed() == 2 and panel.current_text().ends_with("direct a") and not panel.current_text().contains("solution"), "show more: the direct hint")
	panel.show_more()
	check(panel.revealed() == 3 and panel.current_text().ends_with("Solution: solution a"), "then the solution")
	panel.show_more()
	check(panel.revealed() == 3, "no tier past the solution")
	check(int(tiers.get("e_110a_a", 0)) == 3, "reveals kept in the shared dictionary (saved with the game)")
	panel.next_step()
	check(panel.current_id() == "custom_c" and panel.current_text() == "only one tier", "next hint; a one-tier step shows no 'Solution:' label")
	panel.next_step()
	check(panel.current_id() == "e_110a_a" and panel.revealed() == 3, "cycles back, remembering the reveal")
	panel.close_panel()
	panel.open([])
	check(panel.step_count() == 0 and panel.current_text().begins_with("Nothing left"), "nothing to hint at")
	panel.close_panel()
	check(not panel.is_showing(), "closes")
	panel.queue_free()
