extends SceneTree

# GK3HelpScreen (scripts/help_screen.gd): HELPSCREEN.TXT parsing and paging.
# Synthetic text, no textures or fonts.
# Run with: godot --headless --path <project> --script res://tests/test_help_screen.gd

const TEXT := """;///////////////
Alpha                   = 0.5
BackColor               = 10 / 20 / 30
TitleFont               = f_arial_t12
KeyFont                 = f_arial_t12
UseFont                 = f_arial_t8
TLCornerSprite          = help_box_corner_tl
SideSprite              = help_box_side
NumPages                = 2
NextBtnUp               = next_u
ExitBtnHov              = exit_h
Size1                   = 600, 245
Title1                  = Game Controls
NextBtnPos1             = 545, 210
ExitBtnPos1             = 270, 210
PageSections1           = HelpKey, HelpText, LeftClickImage, PauseKey, Missing
Size2                   = 500, 450
Title2                  = Camera Mouse Controls
ExitBtnPos2             = 220, 415
PrevBtnPos2             =   5, 415
PageSections2           = ModifiersText
;// comment
[HelpKey]
Pos = 5, 30
Width = 90
KeyCode = UIKeyType_Help
[HelpText]
Pos = 100, 40
Width = 195
UseText = Show this screen.
[LeftClickImage]
Pos = 310, 40
Sprite = lcmouse
[PauseKey]
Pos = 5, 110
Width = 90
KeyCode = UIKeyType_Pause
[modifierstext]
Pos = 5, 330
Width = 490
UseText = In addition, ...
"""

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _init() -> void:
	var c := GK3HelpScreen.parse(TEXT)
	_check(is_equal_approx(float(c.alpha), 0.5), "alpha")
	_check((c.back_color as Color).is_equal_approx(Color8(10, 20, 30)), "back color r / g / b")
	_check(str(c.title_font) == "f_arial_t12" and str(c.use_font) == "f_arial_t8", "fonts")
	_check(str(c.sprites.tl) == "help_box_corner_tl" and str(c.sprites.side) == "help_box_side" and str(c.sprites.br) == "", "box sprites")
	_check(str(c.buttons.next[0]) == "next_u" and str(c.buttons.exit[2]) == "exit_h", "button art")
	var pages: Array = c.pages
	_check(pages.size() == 2, "two pages")
	var p1: Dictionary = pages[0]
	_check(p1.size == Vector2(600, 245) and str(p1.title) == "Game Controls", "page 1 size/title")
	_check(p1.next_pos == Vector2(545, 210) and p1.exit_pos == Vector2(270, 210), "page 1 buttons")
	_check((p1.sections as Array).size() == 4, "page 1: missing section skipped")
	var key: Dictionary = p1.sections[0]
	_check(str(key.key) == "UIKeyType_Help" and key.pos == Vector2(5, 30) and is_equal_approx(float(key.width), 90.0), "key section")
	_check(str(p1.sections[1].text) == "Show this screen.", "use text section")
	_check(str(p1.sections[2].sprite) == "lcmouse", "sprite section")
	_check(str(pages[1].sections[0].text) == "In addition, ...", "section names are case-insensitive")
	_check((pages[1] as Dictionary).prev_pos == Vector2(5, 415), "page 2 prev button")

	var screen := GK3HelpScreen.new()
	_check(screen.key_label("UIKeyType_Help") == "F1" and screen.key_label("uikeytype_inventory") == "I", "key labels")
	_check(screen.key_label("UIKeyType_Pause") == "", "unbound action: no key")
	screen.set_config_text(TEXT)
	root.add_child(screen)
	screen.open()
	_check(screen.is_showing() and screen.page_index == 0, "opens on page 1")
	_check(screen._title.text == "Game Controls" and screen._box.size == Vector2(600, 245), "page 1 title/size")
	_check(screen._next.visible and not screen._prev.visible, "page 1: next only")
	_check(screen._content.get_child_count() == 4, "page 1: a control per section")
	var labels := []
	for child in screen._content.get_children():
		if child is Label:
			labels.append((child as Label).text)
	_check(labels.has("F1") and labels.has("Show this screen.") and labels.has(""), "page 1 labels (unbound key blank)")
	screen._next.pressed.emit()
	_check(screen.page_index == 1 and screen._prev.visible and not screen._next.visible, "page 2: prev only")
	_check(screen._box.size == Vector2(500, 450), "page 2 size")
	screen.set_page(9)
	_check(screen.page_index == 1, "page index clamped")
	var closed := [false]
	screen.closed.connect(func() -> void: closed[0] = true)
	screen._exit.pressed.emit()
	_check(not screen.is_showing() and closed[0], "exit closes")
	screen.queue_free()
	print("help screen tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
