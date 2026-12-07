extends SceneTree

# Checks for scripts/sidney_email.gd (GK3SidneyEmail; GK3.exe FUN_00649ad1 /
# FUN_0062c34c / FUN_0062c546 / FUN_0062c72c / FUN_0062eba1 / FUN_0062fa0b):
# ESIDNEYEMAIL.TXT parsing, which mail is received when, unread colors, viewing
# (read marks, flags, score events, the delayed hermetic line), NEXT/PREVIOUS
# skipping, the REPLY/COMPOSE/PRINT lines for Grace and Gabriel, the two
# laid-out bodies, save state, the menu bar, and the Mosely print added on
# opening. Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_sidney_email.gd

var checks := 0
var failures := 0

const MAIL := """
[EMail Files]
EMail1 = Hello!

[EMail1]
From	= RT_Nakimura@aol.com
To		= Grace.Nakimura@Euroserve.com
CC		=
Date	= Jul 1, 1998, 7:25am
Subject = Hello!
Body1	= First paragraph.
Body2	= <space>
Body3	= Third paragraph.

[EMail2]
Subject = Greetings
Body1	= Hi.
[EMail3]
Subject = Destiny
Body1	= Dear Grace.
[EMail4]
Subject = Re: Temple of Solomon
Body1	= Requested diagram.
[EMail5]
Subject = Re: Hermetical Symbols
Body1	= Requested information.
[EMail6]
Subject = Lose 30 Pounds In 30 Days!
Body1	= Spam.
"""

const TEXT := """
[Main Screen]
HomeButton		= MAIN MENU
[EMail Screen]
ScreenName		= E-MAIL
Menu1Name		= OPEN
Menu1Item1		= E-MAIL FILE
NewEMail		= NEW E-MAIL
EMailList		= E-Mails:
Next			= NEXT
Previous		= PREVIOUS
HermFile1		= Result of symbol search:
SolomonFile1	= Temple of Solomon Layout
[AddData Screen]
InputComplete	= ** INPUT COMPLETE **
InputPrompt		= FILE NAME:
ScanItem8		= Mose_Prnt
"""

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_parse()
	_test_screen()
	print("sidney_email tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _test_parse() -> void:
	var m := GK3SidneyEmail.parse_emails(MAIL)
	check(m.size() == 6, "six mails")
	check(m[1].from == "RT_Nakimura@aol.com" and m[1].subject == "Hello!" and m[1].cc == "", "header fields")
	check(m[1].body == ["First paragraph.", "", "Third paragraph."], "body lines, <space> = blank")

func _make(log: Array, state: Dictionary) -> GK3SidneyScreen:
	var t := GK3SidneyFiles.parse_text(TEXT)
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(section: String, key: String) -> String: return str(t.get(section.to_lower(), {}).get(key.to_lower(), ""))
	s.files.text_lookup = s.text_lookup
	s.font_info = func(n: String) -> Dictionary:
		return { "font": ThemeDB.fallback_font, "size": 14, "color": Color.GREEN if n.to_upper().ends_with("_GRN") else Color.YELLOW }
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append("sheep " + src)
		if done.is_valid():
			done.call()
	s.play_sound = func(n: String) -> void: log.append("sfx " + n)
	s.ego_name = func() -> String: return str(state.get("ego", "Grace"))
	s.get_timeblock = func() -> String: return str(state.get("tb", "110A"))
	s.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	s.set_flag = func(n: String, on: bool) -> void: state["flag_" + n] = on
	var e := GK3SidneyEmail.new()
	e.emails = GK3SidneyEmail.parse_emails(MAIL)
	e.get_flag = s.get_flag
	e.set_flag = func(n: String) -> void:
		state["flag_" + n] = true
		log.append("flag " + n)
	e.get_var = func(n: String) -> int: return int(state.get("var_" + n, 0))
	e.change_score = func(ev: String) -> void: log.append("score " + ev)
	e.timeblock_order = func() -> int: return GK3TimeblockRules.order_of(str(state.get("tb", "110A")))
	e.is_grace = func() -> bool: return str(state.get("ego", "Grace")) == "Grace"
	s.email = e
	get_root().add_child(s)
	return s

func _test_screen() -> void:
	var log: Array = []
	var state := {}
	var s := _make(log, state)
	var e := s.email
	# Receiving.
	s.open()
	check(e.received_list() == [1, 2, 3], "day 1: three mails")
	s.close()
	state.tb = "312P"
	s.open()
	check(e.received_list() == [1, 2, 3, 4], "312P: temple diagram mail")
	s.close()
	state.tb = "306P"
	s.open()
	check(not e.received.has(5), "306P without the analyzed symbols: no EMail5")
	s.close()
	state["var_SidAnalyzed"] = 1 << 26
	state["flag_Egg"] = true
	s.open()
	check(e.received_list() == [1, 2, 3, 4, 5, 6], "symbols analyzed + Egg: all six")
	s.close()
	state["flag_Egg"] = false
	s.open()
	check(not e.received.has(6), "EMail6 only while Egg is set")
	# New mail notice.
	check(e.has_unread(), "unread mail")
	log.clear()
	e.advance(0.1)
	check(log.has("sfx NEWEMAIL.WAV") and e._new_label.visible, "new mail sound + label")
	e.advance(0.5)
	check(not e._new_label.visible, "label blinks every 0.5 s")
	# The list.
	s.press_main("EMAIL")
	check(e.is_showing() and e._list.visible, "E-Mail opens on the list")
	var subjects := e.list_subjects()
	check(subjects.size() == 5 and subjects[0][0] == "Hello!", "list of received subjects")
	# Viewing.
	log.clear()
	e.view(1)
	check(e.read.has(1) and e._view.visible and not e._list.visible, "viewing marks read")
	check((e._fields["From"] as Label).text == "RT_Nakimura@aol.com", "header shown")
	check(not e._prev.enabled and e._next.enabled, "PREVIOUS off on the first mail")
	e.show_list()
	var colors := e.list_subjects()
	check(colors[0][1] != colors[1][1], "read and unread subjects differ in color")
	e.view(3)
	e.step(1)
	check(e.current == 4, "NEXT")
	check(log.has("flag OpenedTempleDiagram") and log.has("score e_sidney_email_open_temple_diagram"), "temple mail flag + score")
	e.step(1)
	check(e.current == 5 and log.has("score e_sidney_email_open_symbols_from_serres"), "hermetic mail score")
	check(not e._next.enabled, "NEXT off: EMail6 not received")
	log.clear()
	e.advance(2.9)
	check(not log.has("sheep wait StartDialogue(\"02dg4583L2\", 2)"), "hermetic line waits 3 s")
	e.advance(0.2)
	check(log.has("sheep wait StartDialogue(\"02dg4583L2\", 2)"), "hermetic line after 3 s")
	log.clear()
	e.view(5)
	e.advance(3.5)
	check(not log.has("score e_sidney_email_open_symbols_from_serres") and not log.has("sheep wait StartDialogue(\"02dg4583L2\", 2)"), "only on the first view")
	# Skipping a missing mail: EMail4 received, pretend EMail3 isn't.
	e.received.erase(3)
	e.view(4)
	e.step(-1)
	check(e.current == 2, "PREVIOUS skips mail not received")
	e.received[3] = true
	# Buttons.
	log.clear()
	e.view(2)
	e.reply()
	e.view(4)
	e.reply()
	e.received[6] = true
	e.view(6)
	e.reply()
	check(log.has("sheep wait StartDialogue(\"02O240OPF1\", 1)") and log.has("sheep wait StartDialogue(\"02OXR0OPF1\", 1)"), "Grace's replies")
	check(log.filter(func(x): return str(x).begins_with("sheep")).size() == 2, "no reply to EMail6")
	e.compose()
	e.print_mail()
	check(log.has("sheep wait StartDialogue(\"02OXI2ZZ51\", 1)") and log.has("sheep wait StartDialogue(\"02OXJ2ZZ51\", 1)"), "Grace's compose / print")
	state.ego = "Gabriel"
	log.clear()
	e.reply()
	e.compose()
	e.print_mail()
	check(log == ["sheep wait StartDialogue(\"02OXL2ZQR1\", 1)", "sheep wait StartDialogue(\"02OXI2ZQR1\", 1)", "sheep wait StartDialogue(\"02OXJ2ZQR1\", 1)"], "Gabriel's variants")
	state.ego = "Grace"
	# Laid-out bodies.
	e.view(5)
	var images := e._body.get_children().filter(func(c): return c is TextureRect and not c.is_queued_for_deletion())
	check(images.size() == 4 and images[0].position == Vector2(38, 10 + 3 * s.font_height("SID_TEXT_14")), "hermetic symbols stacked 14 px in")
	check(images[1].position.y - images[0].position.y == 94 - 10 and images[3].position.y - images[2].position.y == 94 - 20, "symbol spacing from FUN_0062fa0b")
	e.view(4)
	var boxes := e._body.get_children().filter(func(c): return c is GK3SidneyScreen.Box and not c.is_queued_for_deletion())
	check(boxes.size() == 3 and boxes[1].position == Vector2(100, 137) and boxes[1].size == Vector2(100, 180), "temple boxes from FUN_0062eba1")
	# Menu bar.
	var bar: GK3SidneyScreen.SidMenuBar = e._root.get_meta("menu_bar")
	check(bar.dropdown_count() == 1 and bar.choices(0).size() == 1, "OPEN > E-MAIL FILE")
	e.view(1)
	bar.choices(0)[0].activated.emit()
	check(e._list.visible, "menu choice reopens the list")
	# State.
	var f := GK3SidneyEmail.new()
	f.set_state(e.get_state())
	check(f.read.has(1) and f.read.has(5) and not f.read.has(42), "read state round trip")
	s.close()
	check(not e.is_showing(), "closing Sidney closes E-Mail")
	# Mosely's print on opening (GotPMoselyPrint, from 205P).
	state["flag_GotPMoselyPrint"] = true
	state.tb = "202P"
	s.open()
	check(not s.files.has_file(7), "not before 205P")
	s.close()
	state.tb = "205P"
	s.open()
	check(s.files.has_file(7) and s.is_popup_showing() and s._typing == "Mose_Prnt", "Mosely's print added with the popup")
	s.queue_free()
