extends RefCounted
class_name GK3SidneyMakeId

# GK3SidneyMakeId — Sidney's Make I.D. subscreen. Ported from GK3.exe
# (analysis doc, "Sidney Make ID"); gengine SidneyMakeId gave the structure.
#
# - Jobs 1-15 (exe table 0x72953c: doc coroner blood nytimes freelance emonthly
#   sportsi elec plumb ency shoes auto diaper nopd security). The menu bar has
#   one dropdown per category (MEDICAL 1-3, REPORTER 4-7, REPAIR 8-9, SALES
#   10-13, POLICE 14-15). Choosing a job (FUN_0063355d) sets the header to
#   "<category> ; <job>" and the preview to <gab_|gra_><job>.
# - The mugshots pick Gabriel (1) or Grace (2) and refresh the preview.
# - PRINT IDENTIFICATION (FUN_006338d9):
#     ego Grace                       -> 02O8G5FZ51
#     Grace's picture (ego Gabriel)   -> 02O8G5F961
#     not 202P                        -> 02o8g5fvu1
#     blood (3) / auto (12) / diaper (13)  -> FAKE_ID_BLOODBANK / _CAR / _DIAPERS,
#                                        "might provoke a response" 02O8G5Fq21
#     N.Y. Times (4) / freelance (5)  -> FAKE_ID_NYT_REP / _REPORTER, 02O8G5F772
#     E. Monthly / Sports Ill. (6-7)  -> 02o8g5fnv1
#     anything else                   -> 02o8g5f1k1
#   Printing an ID plays SidPrintID, adds the item and scores
#   e_sidney_makeid_print; an ID already owned gets 0xf724xbl1 instead.

const JOBS := ["doc", "coroner", "blood", "nytimes", "freelance", "emonthly", "sportsi",
	"elec", "plumb", "ency", "shoes", "auto", "diaper", "nopd", "security"]
const CATEGORY_SIZES := [3, 4, 2, 4, 2]   # jobs per dropdown, in order
const GABRIEL := 1
const GRACE := 2
const PRINTABLE := {   # job -> [item, dialogue]
	3: ["FAKE_ID_BLOODBANK", "02O8G5Fq21"],
	4: ["FAKE_ID_NYT_REP", "02O8G5F772"],
	5: ["FAKE_ID_REPORTER", "02O8G5F772"],
	12: ["FAKE_ID_CAR", "02O8G5Fq21"],
	13: ["FAKE_ID_DIAPERS", "02O8G5Fq21"],
}

var screen: GK3SidneyScreen
var ego_name := Callable()       # () -> String
var get_timeblock := Callable()  # () -> String
var has_item := Callable()       # (item) -> bool, the ego's inventory
var add_item := Callable()       # (item)
var change_score := Callable()   # (event)

var character := GABRIEL
var job := 1

var _root: Control
var _header: Label
var _preview: TextureRect


func _t(key: String) -> String:
	return screen.text("MakeID Screen", key)

static func category_of(job_id: int) -> int:
	var first := 1
	for i in CATEGORY_SIZES.size():
		if job_id < first + CATEGORY_SIZES[i]:
			return i + 1
		first += CATEGORY_SIZES[i]
	return CATEGORY_SIZES.size()

# Menu text key for a job ("Menu2Item1" for N.Y. Times).
static func item_key(job_id: int) -> String:
	var first := 1
	for i in CATEGORY_SIZES.size():
		if job_id < first + CATEGORY_SIZES[i]:
			return "Menu%dItem%d" % [i + 1, job_id - first + 1]
		first += CATEGORY_SIZES[i]
	return ""

func image_name() -> String:
	return ("gab_" if character == GABRIEL else "gra_") + str(JOBS[job - 1])

func header_text() -> String:
	return _t("Menu%dName" % category_of(job)) + " ; " + _t(item_key(job))


# ---- UI ----

func is_showing() -> bool:
	return _root != null and _root.visible

func build() -> void:
	if _root != null:
		return
	_root = screen.make_subscreen("MakeId")
	screen.make_main_menu_button(_root, hide)
	var bar := GK3SidneyScreen.SidMenuBar.new(screen, _t("ScreenName"))
	screen.add_menu_bar(_root, bar)
	var job_id := 1
	for c in CATEGORY_SIZES.size():
		var menu := bar.add_dropdown(_t("Menu%dName" % (c + 1)))
		for i in CATEGORY_SIZES[c]:
			var chosen := job_id
			bar.add_choice(menu, _t("Menu%dItem%d" % [c + 1, i + 1]), func() -> void: select_job(chosen))
			job_id += 1
	# FUN_00633144: 426x300 window, centered 15 px below the middle.
	var size := Vector2(426, 300)
	var window := screen.make_window(_root, size, ((GK3SidneyScreen.DESKTOP_SIZE - size) / 2.0 + Vector2(0, 15)).floor())
	(window.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	screen.make_divider(window, 17)
	_header = screen.make_label(window, "", "SID_TEXT_14", Vector2(8, 2), Vector2(size.x - 16, 14))
	_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	# SELECT box (header 76x18 at (22, 29), body 76x175 below).
	var select_head := screen.make_window(window, Vector2(76, 18), Vector2(22, 29))
	(select_head.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
	var select_label := screen.make_label(select_head, _t("Select"), "SID_TEXT_14", Vector2(0, 2), Vector2(76, 14))
	select_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var select_body := screen.make_window(window, Vector2(76, 175), Vector2(22, 46))
	(select_body.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
	_mugshot(window, "GAB_MUGSHOT", Vector2(26, 52), GABRIEL)
	_mugshot(window, "GRA_MUGSHOT", Vector2(26, 137), GRACE)
	screen._image(window, "S_ID_BRACKET", Vector2(96, 128))
	var preview_box := screen.make_window(window, Vector2(259, 168), Vector2(140, 52))
	(preview_box.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
	_preview = TextureRect.new()
	_preview.position = Vector2(142, 54)
	_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	window.add_child(_preview)
	var print_button := GK3SidneyScreen.SidButton.new(screen, _t("Print"), "SID_PDN_10_L", "SID_PDN_10_UL")
	print_button.size = Vector2(135, 13)
	print_button.position = Vector2(263, 246)
	print_button.activated.connect(print_id)
	window.add_child(print_button)
	_refresh()

func _mugshot(parent: Control, texture_name: String, pos: Vector2, who: int) -> void:
	var b := TextureButton.new()
	b.texture_normal = screen.texture(texture_name)
	b.position = pos
	if b.texture_normal != null:
		b.size = b.texture_normal.get_size()
	b.pressed.connect(func() -> void: select_character(who))
	parent.add_child(b)

func show() -> void:
	build()
	_root.visible = true

func hide() -> void:
	if _root != null:
		_root.visible = false

func select_job(job_id: int) -> void:
	job = clampi(job_id, 1, JOBS.size())
	_refresh()

func select_character(who: int) -> void:
	character = who
	_refresh()

func _refresh() -> void:
	if _root == null:
		return
	_header.text = header_text()
	_preview.texture = screen.texture(image_name())
	if _preview.texture != null:
		_preview.size = _preview.texture.get_size()

func _say(id: String) -> void:
	screen.run_dialogue(id, 1)

# FUN_006338d9.
func print_id() -> void:
	var ego := str(ego_name.call()) if ego_name.is_valid() else "Gabriel"
	if ego.nocasecmp_to("Grace") == 0:
		_say("02O8G5FZ51")
		return
	if character == GRACE and ego.nocasecmp_to("Gabriel") == 0:
		_say("02O8G5F961")
		return
	if not get_timeblock.is_valid() or str(get_timeblock.call()).to_upper() != "202P":
		_say("02o8g5fvu1")
		return
	if PRINTABLE.has(job):
		var item: String = PRINTABLE[job][0]
		if has_item.is_valid() and bool(has_item.call(item)):
			_say("0xf724xbl1")
			return
		screen.sound("SIDPRINTID.WAV")
		_say(PRINTABLE[job][1])
		if add_item.is_valid():
			add_item.call(item)
		if change_score.is_valid():
			change_score.call("e_sidney_makeid_print")
	elif job == 6 or job == 7:
		_say("02o8g5fnv1")
	else:
		_say("02o8g5f1k1")
