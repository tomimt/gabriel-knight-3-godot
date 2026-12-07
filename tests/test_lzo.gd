extends SceneTree

# GK3Lzo (LZO1X decompression, barn compression type 2). Hand-built streams;
# the real-data check against minilzo is tests/test_brn_survey.gd territory.

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

const EOS := [0x11, 0x00, 0x00]   # M4 match with offset 0 = end of stream

func _stream(bytes: Array) -> PackedByteArray:
	return PackedByteArray(bytes + EOS)

func _init() -> void:
	# First byte > 17: (byte - 17) literals; >= 4 continues as a first literal run.
	var lit := GK3Lzo.decompress(_stream([21, 97, 98, 99, 100]), 4)
	_check(lit.get_string_from_ascii() == "abcd", "leading literal run")
	# < 4 leading literals, then an M2 match (t >= 64): distance 2, length 6 overlaps.
	var overlap := GK3Lzo.decompress(_stream([19, 97, 98, 164, 0]), 8)
	_check(overlap.get_string_from_ascii() == "abababab", "overlapping match repeats its pattern")
	# Non-overlapping: "abcd" then distance 4 (t=64|3<<2 -> (t>>2)&7=3, +1), length 3 (t>>5=2).
	var copy := GK3Lzo.decompress(_stream([21, 97, 98, 99, 100, 64 | (3 << 2), 0]), 7)
	_check(copy.get_string_from_ascii() == "abcdabc", "plain back-reference")
	# Match's low two bits add trailing literals (match_next).
	var trailing := GK3Lzo.decompress(_stream([19, 97, 98, 164 | 1, 0, 120]), 9)
	_check(trailing.get_string_from_ascii() == "ababababx", "trailing literal after a match")
	# Literal run from the main loop: t < 16 -> t + 3 literals (here 0 + 3 after a match).
	var main_lit := GK3Lzo.decompress(_stream([19, 97, 98, 164, 0, 0x01, 120, 121, 122, 123]), 12)
	_check(main_lit.get_string_from_ascii() == "ababababxyz{", "main-loop literal run (t + 3)")
	# Corrupt input: a back-reference before the start, too much output, truncation.
	_check(GK3Lzo.decompress(_stream([19, 97, 98, 64 | (7 << 2), 5]), 64).is_empty(), "look-behind past the start fails")
	_check(GK3Lzo.decompress(_stream([19, 97, 98, 164, 0]), 4).is_empty(), "output larger than expected fails")
	_check(GK3Lzo.decompress(PackedByteArray([21, 97, 98]), 4).is_empty(), "truncated literal run fails")
	_check(GK3Lzo.decompress(PackedByteArray(), 4).is_empty(), "empty input")
	print("lzo tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
