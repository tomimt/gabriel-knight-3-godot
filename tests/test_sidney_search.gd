extends SceneTree

# Checks for scripts/sidney_search.gd (GK3SidneySearch; GK3.exe FUN_0064f7f1 /
# FUN_0064f1f5 / FUN_00490df2, SIDSEARCH.TXT, SIDNEYDIALOG.TXT): term parsing
# and lookup, the HTML tokenizer, page fonts, scores once, flags named after
# pages, dialogue triggers (Onetime, LSR range with the LSR item, flag
# conditions, several lines), history (back / forward / 10 max), missing links,
# and state. Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_sidney_search.gd

var checks := 0
var failures := 0

const TERMS := """
// Search subjects
[Vampire.html]
text=vampire,vampires,Dracula's kin

[chessboard.html]
text=chessboard,chessboards

[solomon.html]
text=solomon,king solomon
"""

const DIALOG := """
[chessboard.html]
ME=02o2r58a71
Flag=Chessboard_dlg
LSR=4			// must have at least pisces
LSRMax=5
Flags=LockedSquare
Onetime=1

[solomon.html]
ME=02OB92Z2M1,02OB92Z2M2
Flag=solomon_dlg
Flags=GotClueNote1,!Hexagram

[templefloorplan.html]
ME=02O3H2ZTF1
Flag=templefloorplan_dlg
"""

const PAGES := {
	"vampire.html": "<HTML><HEAD><TITLE>Vampires</TITLE></HEAD><BODY>\n<P><FONT SIZE=+2>Entries containing 'vampire':</FONT><HR ALIGN=LEFT>\n<LI><A HREF=\"treatise.html\">18th century Vampires treatise</A><BR>\n<LI><A HREF=\"!HTML_rus/missing.html\">Nowhere</A><BR></BODY></HTML>",
	"treatise.html": "<HTML><BODY><B>Bold</B> and <I>italic</I> &amp; &quot;quoted&quot;<P>Next</BODY></HTML>",
	"chessboard.html": "<HTML><BODY>Chessboard</BODY></HTML>",
	"solomon.htm": "<HTML><BODY>Solomon <IMG SRC=\"search-hexagram\"></BODY></HTML>",
	"templefloorplan.html": "<HTML><BODY>Floor plan</BODY></HTML>",
}

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_parsing()
	_test_screen()
	print("sidney_search tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _test_parsing() -> void:
	var terms := GK3SidneySearch.parse_terms(TERMS)
	check(terms.get("vampires", "") == "vampire.html" and terms.get("dracula's kin", "") == "vampire.html", "terms (lowercase, commas)")
	var trig := GK3SidneySearch.parse_triggers(DIALOG)
	check(trig.chessboard.lsr == 4 and trig.chessboard.lsr_max == 5 and trig.chessboard.onetime and trig.chessboard.flag == "Chessboard_dlg", "trigger fields")
	check(trig.solomon.mes.size() == 2 and trig.solomon.flags == [["GotClueNote1", false], ["Hexagram", true]], "several lines, ! flags")
	check(GK3SidneySearch.page_key("Vampire.html") == "vampire" and GK3SidneySearch.page_key("templefloorplan.htm") == "templefloorplan", "page keys")
	var tokens := GK3SidneySearch.tokenize("<P>Hello <B>world</B> 1 < 2 &amp; done<BR>")
	check(tokens.size() == 7 and tokens[0].tag == "p" and tokens[1].text == "Hello " and tokens[2].tag == "b" and tokens[4].close and tokens[6].tag == "br", "tokens")
	check(tokens[5].text == " 1 < 2 & done", "a bare '<' stays text, entities decoded")
	check(GK3SidneySearch.tokenize("<FONT SIZE=+2>x</FONT>")[0].attrs.size == "+2", "attributes")
	check(GK3SidneySearch.link_target("!HTML_rus/divination.html") == "divination.html" and GK3SidneySearch.link_target("#top") == "", "link targets")
	check(GK3SidneySearch.page_font(true, true, false, false, false) == "F_TIMES_B_2" and GK3SidneySearch.page_font(false, false, false, false, true) == "F_TIMES_L" and GK3SidneySearch.page_font(false, false, true, false, false) == "F_TIMES_I", "page fonts")

func _test_screen() -> void:
	var log: Array = []
	var state := { "items": {} }
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(section: String, key: String) -> String:
		return { "notfound": "Subject not found.", "screenname": "SEARCH", "search": "SEARCH", "reset": "RESET", "back": "BACK", "forward": "FORWARD", "homebutton": "MAIN MENU" }.get(key.to_lower(), "")
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src)
		if done.is_valid():
			done.call()
	s.play_sound = func(_n: String) -> void: pass
	s.ego_name = func() -> String: return "Grace"
	var q := GK3SidneySearch.new()
	q.terms = GK3SidneySearch.parse_terms(TERMS)
	q.triggers = GK3SidneySearch.parse_triggers(DIALOG)
	q.html_loader = func(name: String) -> String: return str(PAGES.get(name.to_lower(), ""))
	q.flag_names = { "vampire": true, "chessboard": true }
	q.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	q.set_flag = func(n: String) -> void:
		state["flag_" + n] = true
		log.append("flag " + n)
	q.get_var = func(n: String) -> int: return int(state.get("var_" + n, 0))
	q.has_item = func(i: String) -> bool: return state.items.has(i)
	q.change_score = func(e: String) -> void: log.append("score " + e)
	q.noun_verb_count = func(_n: String, _v: String) -> int: return int(state.get("fixed", 0))
	s.get_flag = q.get_flag
	s.search = q
	get_root().add_child(s)
	s.open()
	s.press_main("SEARCH")
	check(q.is_showing(), "Search opens")
	check(not q.search("werewolf") and q.popup.is_open() and q.popup.message.text == "Subject not found.", "unknown subject")
	q.popup.hide_popup()
	log.clear()
	check(q.search("  VAMPIRES "), "found (case/space-insensitive)")
	check(log.has("score e_sidney_search_vampires") and log.has("flag vampire"), "score + page flag")
	check(q._page.get_parsed_text().contains("Entries containing 'vampire':") and q._page.get_parsed_text().contains("18th century Vampires treatise"), "page rendered")
	log.clear()
	q.search("vampire")
	check(not log.has("score e_sidney_search_vampires"), "scored once")
	# Links.
	check(q.open_page(GK3SidneySearch.link_target("treatise.html"), true) and q.current_page == "treatise.html", "link followed")
	check(q._page.get_parsed_text().contains("& \"quoted\""), "entities decoded")
	check(not q.open_page(GK3SidneySearch.link_target("!HTML_rus/missing.html"), true) and q.current_page == "treatise.html", "missing page: nothing happens")
	# History.
	check(q.history == ["vampire.html", "vampire.html", "treatise.html"] and q.history_index == 2, "history")
	q.back()
	check(q.current_page == "vampire.html" and q.history_index == 1 and q._forward.enabled, "back")
	q.forward()
	check(q.current_page == "treatise.html" and not q._forward.enabled, "forward")
	q.back()
	q.open_page("chessboard.html", true)
	check(q.history.back() == "chessboard.html" and q.history.size() == 3, "visiting after back drops the forward pages")
	for i in 12:
		q.open_page("treatise.html", true)
	check(q.history.size() == 10, "ten pages at most")
	# Dialogue triggers.
	log.clear()
	state["flag_LockedSquare"] = true
	state["var_LSRState"] = 4
	q.open_page("chessboard.html", true)
	check(not str(log).contains("02o2r58a71"), "LSR range needs the LSR item")
	state.items["LSR"] = true
	state["var_LSRState"] = 6
	q.open_page("chessboard.html", true)
	check(not str(log).contains("02o2r58a71"), "past LSRMax")
	state["var_LSRState"] = 5
	q.open_page("chessboard.html", true)
	check(str(log).contains("02o2r58a71") and log.has("flag Chessboard_dlg"), "trigger plays, flag set")
	log.clear()
	q.open_page("chessboard.html", true)
	check(not str(log).contains("02o2r58a71"), "Onetime")
	log.clear()
	q.open_page("solomon.html", true)
	check(not str(log).contains("02OB92Z2M1"), "required flag missing")
	state["flag_GotClueNote1"] = true
	q.open_page("solomon.html", true)
	check(log.has("wait StartDialogue(\"02OB92Z2M1\", 1); wait StartDialogue(\"02OB92Z2M2\", 1)"), "both lines in order; .htm fallback")
	log.clear()
	q.open_page("solomon.html", true)
	check(str(log).contains("02OB92Z2M1"), "not Onetime: plays again")
	state["flag_Hexagram"] = true
	log.clear()
	q.open_page("solomon.html", true)
	check(not str(log).contains("02OB92Z2M1"), "! flag set blocks it")
	# templefloorplan: with LockedHexagram and the coordinate device used on
	# Grace, the trigger's last line closes Sidney (message 9999 -> R25).
	q.open_page("templefloorplan.html", true)
	check(s.is_showing(), "templefloorplan without the conditions: Sidney stays")
	state.erase("flag_templefloorplan_dlg")
	state["flag_LockedHexagram"] = true
	state["fixed"] = 1
	q.open_page("templefloorplan.html", true)
	check(not s.is_showing() and s.exit_location == "", "templefloorplan trigger with the conditions: Sidney closes")
	s.open()
	s.press_main("SEARCH")
	# Reset and state.
	q.reset()
	check(not q._page_bg.visible and q._input.text == "", "reset clears")
	var other := GK3SidneySearch.new()
	other.set_state(q.get_state())
	check(other.history == q.history and other.history_index == q.history_index, "state round trip")
	s.queue_free()
