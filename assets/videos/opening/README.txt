Place converted opening cinematic files here.

Expected playable formats for current launcher:
- .ogv (recommended for default Godot builds)
- .webm (if your Godot build supports it)

The launch sequence is manifest-driven via `config/opening_cinematics.cfg` and plays clips before loading the interpreter scene.

If a manifest clip points to a `.bik` source and no playable output exists yet, the launcher can auto-convert it to `.ogv` using:
- `paths.BinkBridge` (`res://native/bin/gk3_bink_to_ogv.exe`)
- `paths.FFmpeg` (default `ffmpeg` from PATH)

Suggested ffmpeg conversion command from original Bink file:
ffmpeg -i "D:/pelit/gog/Games/Gabriel Knight 3/Data/intro.bik" -c:v libtheora -q:v 7 -c:a libvorbis -q:a 5 "d:/godot/projects/gabriel-knight-3/assets/videos/opening/intro.ogv"

If no manifest clips can be resolved, startup falls back to auto-discovery in this folder and then continues to gameplay.
