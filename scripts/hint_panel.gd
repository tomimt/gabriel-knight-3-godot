extends Control
class_name GK3HintPanel

# GK3HintPanel — the "hints everywhere" window (GK3HintBook; opened by the
# option bar's hint button outside the driving map). One step at a time: its
# first hint, "Show more" for the next tier (the last is the solution), and
# "Next hint" to cycle through the other open steps. How far each step was
# revealed is kept in `tiers` (id -> hints shown), saved with the game.

signal closed

var tiers := {}            # step id -> number of hints revealed (1..3)
var _steps: Array = []     # GK3HintBook entries
var _index := 0

var _title: Label
var _counter: Label
var _text: Label
var _more: Button
var _next: Button
var _close: Button

func _init() -> void:
	name = "HintPanel"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.5)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(420, 0)
	panel.add_child(box)
	_title = Label.new()
	_title.text = "Hint"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_counter = Label.new()
	_counter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_counter.modulate = Color(1, 1, 1, 0.7)
	box.add_child(_counter)
	_text = Label.new()
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size = Vector2(420, 72)
	box.add_child(_text)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 12)
	box.add_child(buttons)
	_more = Button.new()
	_more.text = "Show more"
	_more.pressed.connect(show_more)
	buttons.add_child(_more)
	_next = Button.new()
	_next.text = "Next hint"
	_next.pressed.connect(next_step)
	buttons.add_child(_next)
	_close = Button.new()
	_close.text = "Close"
	_close.pressed.connect(close_panel)
	buttons.add_child(_close)

# Shows the open steps (GK3HintBook.relevant), starting with the first.
func open(steps: Array) -> void:
	_steps = steps
	_index = 0
	visible = true
	_refresh()

func close_panel() -> void:
	if visible:
		visible = false
		closed.emit()

func is_showing() -> bool:
	return visible

func step_count() -> int:
	return _steps.size()

func current_id() -> String:
	return str(_steps[_index].id) if _index < _steps.size() else ""

# Hints of the current step revealed so far (at least the first).
func revealed() -> int:
	if _index >= _steps.size():
		return 0
	var step: Dictionary = _steps[_index]
	return clampi(int(tiers.get(str(step.id), 1)), 1, (step.hints as Array).size())

func current_text() -> String:
	return _text.text

func show_more() -> void:
	if _index >= _steps.size():
		return
	var step: Dictionary = _steps[_index]
	tiers[str(step.id)] = mini(revealed() + 1, (step.hints as Array).size())
	_refresh()

func next_step() -> void:
	if _steps.size() > 1:
		_index = (_index + 1) % _steps.size()
		_refresh()

func _refresh() -> void:
	if _steps.is_empty():
		_counter.text = ""
		_text.text = "Nothing left to hint at here right now. Try another place, or look around for anything you haven't examined or talked about yet."
		_more.disabled = true
		_next.disabled = true
		return
	var step: Dictionary = _steps[_index]
	var hints: Array = step.hints
	var shown := revealed()
	tiers[str(step.id)] = shown
	var parts := PackedStringArray()
	for i in shown:
		parts.append(("Solution: " if i == hints.size() - 1 and hints.size() == GK3HintBook.TIERS else "") + str(hints[i]))
	_text.text = "\n\n".join(parts)
	_counter.text = "Step %d of %d   -   hint %d of %d" % [_index + 1, _steps.size(), shown, hints.size()]
	_more.disabled = shown >= hints.size()
	_more.text = "Show solution" if shown == hints.size() - 1 and hints.size() == GK3HintBook.TIERS else "Show more"
	_next.disabled = _steps.size() < 2
