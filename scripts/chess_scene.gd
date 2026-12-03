class_name GK3ChessScene
extends GK3CustomScene

# TE1 "custom=Chess": the temple porch chessboard (GK3.exe ChessScene,
# vtable 0x673d74; registered by FUN_0045679b). Gabriel jumps knight's moves
# over 8x8 tiles te1floor<a-h><1-8> (column a-h, row 1-8), lighting the 16
# sword tiles off one by one; plain tiles fall away behind him, skulls and
# spent swords drop him. All 16 swords then the door tile (row 7, column 4)
# wins (Sheep ValidMove$).
#
#   FUN_00456ac7  scene load: board from the exe table, FUN_00456e54
#   FUN_00456e54  init: Te1GabeRow/Column -1, FLOOR / FLOOR_TILES WALK counts 0,
#                 Te1SwordCount 0, AllSwords clear, Te1godoor reset
#   FUN_00456f39  scene functions (below)
#   FUN_00456b81  click hook (vtable +0x110): tile clicks set the Te1Tile* and
#                 Te1Move* variables for the JUMP actions; a floor click while on
#                 the board runs SCENE:JUMP; "te1tilefloor" plays 1SERM44V51
#   FUN_00456dfa  notify 1000: a plain tile drops 750 ms after takeoff
#   FUN_004574b9  Te1Light<c><r> / Te1UnLight<c><r>: code-built texture swaps on
#                 the tile, te1sword<b|w>_glow / te1sword<b|w> ((r + c) even = b)
#
# Cell values: 0 plain, 1 lit sword, 2 sword (unlit), 3 skull, 4 gone.

const DROP_DELAY := 0.75   # takeoff timer 0x2ee ms

# Hooks (besides GK3CustomScene's).
var set_scene_texture := Callable()  # (model: String, texture: String) -> void
var set_flag := Callable()           # (name: String, on: bool) -> void
var execute_action := Callable()     # (noun: String, verb: String) -> void

var board: Array = []   # exe table 0x6ee23c
var cells: Array = []   # +0x17c, row * 8 + column
var _drop_tile := ""    # +0x9c
var _drop_timer := -1.0

func _init(board_table: Array = []) -> void:
	board = board_table

static func tile_model(row: int, column: int) -> String:
	return "te1floor%c%d" % [0x61 + column, row + 1]

func scene_loaded() -> void:
	_drop_timer = -1.0
	cells = board.duplicate()
	_init_state()

func _init_state() -> void:
	_set_var("Te1GabeRow", -1)
	_set_var("Te1GabeColumn", -1)
	_set_nv_count("FLOOR", "WALK", 0)
	_set_nv_count("FLOOR_TILES", "WALK", 0)
	_set_var("Te1SwordCount", 0)
	_flag("AllSwords", false)
	_sheep("StartAnimation(\"Te1godoor\"); StopAnimation(\"Te1godoor\");")

func scene_function(function_name: String, done: Callable) -> void:
	var name := function_name.to_lower()
	if name == "restart":
		# FUN_00456f39 returns without running the callback here.
		_init_state()
		return
	if cells.size() != 64:
		_finish(done)
		return
	var swords := _var("Te1SwordCount")
	var row := _var("Te1GabeRow")
	var column := _var("Te1GabeColumn")
	var tile := tile_model(row, column)
	var index := row * 8 + column
	match name:
		"centerme":
			_set_var("Te1MoveCode", 1 if swords == 16 and column == 4 and row == 7 else 0)
		"landed":
			var cell := _cell(index)
			if cell == 1:
				_unlight(row, column)
				_sheep("PlaySound(\"te1swordoff\");")
				swords += 1
				cells[index] = 2
				if swords == 16:
					_flag("AllSwords", true)
			elif cell == 2 or cell == 3:
				_drop(tile)
				cells[index] = 4
		"badland":
			_drop(tile)
			cells[index] = 4
		"takeoff":
			if _cell(index) == 0:
				_drop_tile = tile
				_drop_timer = DROP_DELAY
				cells[index] = 4
		"reset", "cleartiles":
			var lit := name == "reset"
			for i in 64:
				cells[i] = 1 if lit and int(board[i]) == 2 else int(board[i])
				_show(tile_model(i >> 3, i & 7), true)
			for i in 64:
				if int(board[i]) == 2:
					if lit:
						_light(i >> 3, i & 7)
					else:
						_unlight(i >> 3, i & 7)
			swords = 0
			_flag("AllSwords", false)
		"hidecurrenttile":
			_show(tile, false)
	_set_var("Te1SwordCount", swords)
	_finish(done)

# FUN_00456b81. Returns true when the click is handled here.
func on_click(object_name: String) -> bool:
	var name := object_name.to_lower()
	var gabe_row := _var("Te1GabeRow")
	if name.begins_with("te1floor") and name.length() >= 10 and cells.size() == 64:
		var column := name.unicode_at(8) - 0x61
		var row := name.unicode_at(9) - 0x31
		if row < 0 or row > 7 or column < 0 or column > 7:
			return false
		_set_var("Te1TileRow", row)
		_set_var("Te1TileColumn", column)
		_set_var("Te1TileState", _cell(row * 8 + column))
		var move_type := 0
		if gabe_row < 0:
			move_type = 1 if row == 0 else 0
		else:
			var dc := column - _var("Te1GabeColumn")
			var dr := row - gabe_row
			if absi(dc) < 3 and absi(dr) < 3 and absi(dr) + absi(dc) < 4:
				_set_var("Te1MoveCode", dr * 5 + 12 + dc)
				move_type = 1 if absi(dr) + absi(dc) == 3 else 2
		_set_var("Te1MoveType", move_type)
		return false
	if gabe_row < 0:
		return false
	if name == "te1tilefloor":
		_sheep("StartDialogue(\"1SERM44V51\", 1);")
		return true
	# Off the board: jump off from row 0, too far otherwise (noun 0x40d SCENE,
	# verb 0x6f JUMP).
	_set_var("Te1MoveType", 1 if gabe_row == 0 else 2)
	if execute_action.is_valid():
		execute_action.call("SCENE", "JUMP")
	return true

func advance(delta: float) -> void:
	if _drop_timer < 0.0:
		return
	_drop_timer -= delta
	if _drop_timer <= 0.0:
		_drop_timer = -1.0
		_drop(_drop_tile)

func _drop(tile: String) -> void:
	_show(tile, false)
	_sheep("PlaySound(\"te1trapdooropen\");")

func _light(row: int, column: int) -> void:
	_texture(tile_model(row, column), "te1swordb_glow" if (row + column) % 2 == 0 else "te1swordw_glow")

func _unlight(row: int, column: int) -> void:
	_texture(tile_model(row, column), "te1swordb" if (row + column) % 2 == 0 else "te1swordw")

func _texture(model: String, texture: String) -> void:
	if set_scene_texture.is_valid():
		set_scene_texture.call(model, texture)

func _cell(index: int) -> int:
	return int(cells[index]) if index >= 0 and index < cells.size() else -1

func _var(n: String) -> int:
	return int(get_var.call(n)) if get_var.is_valid() else 0

func _set_var(n: String, v: int) -> void:
	if set_var.is_valid():
		set_var.call(n, v)

func _flag(n: String, on: bool) -> void:
	if set_flag.is_valid():
		set_flag.call(n, on)

func close() -> void:
	_drop_timer = -1.0

func get_state() -> Dictionary:
	return { "cells": cells.duplicate() }

func set_state(state: Dictionary) -> void:
	var saved: Array = state.get("cells", [])
	if saved.size() != 64:
		return
	cells = saved.duplicate()
	for i in 64:
		var c := int(cells[i])
		_show(tile_model(i >> 3, i & 7), c != 4)
		if board.size() == 64 and int(board[i]) == 2:
			if c == 1:
				_light(i >> 3, i & 7)
			else:
				_unlight(i >> 3, i & 7)
