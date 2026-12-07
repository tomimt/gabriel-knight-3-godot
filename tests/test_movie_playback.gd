extends SceneTree

# interpreter.movie_base_name / movie_rect: how Sheep movie names map to Data
# files and where a movie is drawn (gengine VideoHelper / VideoPlayer::RefreshUI).

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: %s" % label)

func _init() -> void:
	var script = load("res://scripts/interpreter.gd")

	# The shipped scripts pass both forms; timeblock names have no extension.
	_check(script.movie_base_name("DAY2-1.bik") == "DAY2-1", "extension .bik stripped")
	_check(script.movie_base_name("DAY3-A.BIK") == "DAY3-A", "extension case-insensitive")
	_check(script.movie_base_name("Parch1Geo.avi") == "Parch1Geo", "extension .avi stripped")
	_check(script.movie_base_name("DAY3-1") == "DAY3-1", "no extension kept")
	_check(script.movie_base_name("202Aend") == "202Aend", "timeblock movie kept")

	var video := Vector2(640, 480)
	# 16:9 window: letterboxed, aspect kept, capped at 2x per axis.
	var r: Rect2 = script.movie_rect(Vector2(1920, 1080), video, true)
	_check(r.size == Vector2(1280, 960), "1080p: 2x cap before the height fills (%s)" % r.size)
	_check(r.position == Vector2(320, 60), "1080p: centred (%s)" % r.position)
	r = script.movie_rect(Vector2(1280, 720), video, true)
	_check(r.size == Vector2(960, 720) and r.position == Vector2(160, 0), "720p: fit height, 4:3 kept (%s)" % r)
	r = script.movie_rect(Vector2(3840, 2160), video, true)
	_check(r.size == Vector2(1280, 960), "4K: no more than 2x (%s)" % r.size)
	_check(r.position == Vector2(1280, 600), "4K: centred (%s)" % r.position)
	r = script.movie_rect(Vector2(1024, 768), video, true)
	_check(r.size == Vector2(1024, 768) and r.position == Vector2.ZERO, "4:3 window: fills (%s)" % r)
	r = script.movie_rect(Vector2(1920, 1080), video, false)
	_check(r.size == video and r.position == Vector2(640, 300), "PlayMovie: native size, centred (%s)" % r)
	r = script.movie_rect(Vector2(1920, 1080), Vector2.ZERO, true)
	_check(r == Rect2(0, 0, 1920, 1080), "unknown frame size: whole area")

	print("movie_playback tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
