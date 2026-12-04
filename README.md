# Gabriel Knight 3 Godot Interpreter (Prototype)

This project is a starting point to load and render the classic **Gabriel Knight 3** content inside Godot.

## Playing (standalone build)
You need your own copy of Gabriel Knight 3 (the GOG release). This program
contains no game data: it reads the files of your installation.

1. Copy `gk3-godot.exe` into the Gabriel Knight 3 folder, next to `GK3.exe` and the `Data` folder.
2. (Optional, for the movies) Put `ffmpeg.exe` in the same folder (an FFmpeg on
   the PATH environment variable works too). The game's
   movies are Bink/AVI files; FFmpeg converts each one once, on first play, to
   Ogg Theora (cached in `%APPDATA%/Godot/app_userdata/`). Without FFmpeg the
   movies are skipped and "FFmpeg needed for video conversion" is shown briefly.
   Any recent Windows FFmpeg build with Bink support works (e.g. from
   https://www.gyan.dev/ffmpeg/builds/).
3. Run `gk3-godot.exe`.

To keep the program elsewhere, create `gk3-godot.cfg` next to it:

```ini
[paths]
DataDir="C:/GOG Games/Gabriel Knight 3/Data"
FFmpeg="C:/ffmpeg/bin/ffmpeg.exe"
```

Lookup order and details: `scripts/game_paths.gd`.

### Making the build
Install the Godot 4.5.1 export templates (Editor → Manage Export Templates),
then use the "Windows Desktop" preset in `export_presets.cfg` (one `.exe` with the
pack embedded; tests, docs and native tools are excluded):

```text
D:/godot/Godot_v4.5.1-stable_win64_console.exe --headless --path . --export-release "Windows Desktop" build/windows/gk3-godot.exe
```

## License
GPL-3.0 (see `LICENSE`). Gabriel Knight 3 and its data are the property of their
owners and are not part of this project.

## Workflow (development)
1. Set `DataDir` in `config/gabriel_knight_3_paths.cfg` to point to GOG installation `Data` folder (editor builds only; exported builds look next to the executable).
2. Configure opening clips in `config/opening_cinematics.cfg`.
3. Set initial playable state in `config/game_startup.cfg` (`StartLocation` and `StartTimeblock`).
4. (Optional) Pre-convert `.bik` cinematic(s) to `.ogv` and place them in `assets/videos/opening/`.
5. Or let startup auto-convert configured `.bik` clips with FFmpeg (or the optional `native/bin/gk3_bink_to_ogv.exe` bridge).
6. Run `scenes/main.tscn`.
7. In `scripts/interpreter.gd`, call `load_game_folder(path)` then `replace_texture(model_path, texture_path)`.

## Structure
- `scenes/` : main UI/game scenes
- `scripts/` : core interpreter + asset management
- `assets/` : placeholder models/textures
- `config/` : path and replacement config

## Notes
- Startup now runs a manifest-driven opening cinematic sequence from `config/opening_cinematics.cfg` before loading the interpreter scene.
- The default startup order mirrors G-Engine: `Sierra.avi` first, then `intro.bik` on first run only.
- The interpreter start state is now configurable through `config/game_startup.cfg` and defaults to `R25` / `110A` to mirror G-Engine's day-1 start.
- Opening captions are supported during cinematics (`.srt` recommended), with a best-effort parser for simple `.yak`-style caption lines.
- If a configured caption path points to a `.yak` asset name (for example `DAY3-3.yak`) and no loose file exists, startup attempts BRN asset extraction through `asset_loader.gd`.
- If a configured source clip is only available as `.bik`, startup can auto-convert it to `.ogv` through the native bridge (`paths.BinkBridge`) and FFmpeg (`paths.FFmpeg`).
- Scene audio now falls back to FFmpeg for unsupported GK3 WAV codecs (for example `2MENFOLLOW.WAV`), transcoding to PCM before creating a Godot `AudioStreamWAV`.
- `asset_loader.gd` reads the documented GK3 Barn TOC structure and indexes the original archives.
- `find_asset()`, `read_asset()`, and `extract_asset()` provide name-based access using deterministic archive priority.
- Uncompressed resources can currently be read or extracted directly.
- GK3's compact RGB565 texture format is decoded into a Godot `Image` and applied to the BSP preview material.
- Magenta-like texture pixels use GK3's alpha-test transparency rule and are decoded as fully transparent RGBA pixels; BSP materials use alpha scissor rendering.
- Native `NECS` BSP scene geometry is decoded into a Godot `ArrayMesh` with per-surface textures and baked lightmaps.
- BSP surface texture names are retained, extensionless names resolve against GK3 texture extensions, and the first 32 unique textures are cached for the initial preview.
- Godot's 256-surface mesh limit is respected; surfaces beyond that limit are currently grouped into the final mesh surface.
- BSP surfaces use GK3's baked lighting: each scene variant's `.MUL` lightmaps (named after the scene asset, e.g. `R25_A.SCN` -> `R25_A.MUL`; `_E`/`_M`/`_N` are other times of day) are packed into one atlas, and `shaders/gk3_lightmapped.gdshader` renders `diffuse x lightmap x 2` unlit, as the original does. The multiply is in gamma space; this project's Compatibility renderer passes unshaded `ALBEDO` to the screen unchanged.
- BSP ambient-light probes are converted to up to 64 Godot `OmniLight3D` nodes, colored from the scene's own lightmaps. With lightmaps they only light actors and props; scenes without a `.MUL` (DEFAULT, TE2A, TE2B) fall back to lighting the BSP with them.
- The scene sun uses `DirectionalLight3D` with four-split cascaded shadows (affects actors and non-lightmapped scenes); BSP ambient probes remain shadowless `OmniLight3D` nodes for performance.
- The first playable resource state is identified as location `CD1` at timeblock `102P`, using `CD1.SIF`, `CD1102P.SIF`, and `CD1_A.SCN`. Actor placement and Sheep logic are not yet executed.
- SCN `[SKYBOX]` faces (and `azimuth`) become the environment sky (`shaders/gk3_skybox.gdshader`): a cubemap lookup by view direction with GK3's face corrections, fixed in the world as the camera turns. Missing faces reuse another face, as in gengine.
- The original skybox images are LDR, not HDRI, but they are still suitable as the visible background. They should not be used as HDR reflection or image-based lighting sources; Godot's separate ambient environment and directional sun provide scene lighting.
- Scene soundtracks (SIF [AMBIENT] .STK files, Sheep PlaySoundTrack, ANM soundtrack keywords) play through `GK3SoundtrackPlayer`: wait/sound/PRS nodes, repeat limits, random rolls, volume, fades, stop methods and 3D positions.
- Type-2 LZO assets are decompressed in GDScript (`scripts/lzo.gd`, a port of minilzo's `lzo1x_decompress`; byte-identical to the old native bridge on the real data, and faster since there's no process per asset).
- MP3-in-WAV voice files (format 0x55, most of the dialogue) play through Godot's `AudioStreamMP3`; PCM/IMA WAVs decode natively. FFmpeg is only a fallback for audio.
- Additional native GK3 format decoders are the next steps.

### Camera controls

- The mouse is for interaction by default: left click walks or opens an object's verbs, right click opens the option bar (see below).
- `M` or the middle mouse button switches to mouse look: the mouse (captured) turns the camera and clicks don't interact. Press it again, or `Escape`, to go back. Opening a menu, screen or action bar also switches back.
- The arrow keys turn the camera too.
- `WASD` moves the camera; hold `Shift` to move faster.
- `Space` and `Ctrl` move vertically.
- Camera movement stays inside the scene's camera bounds (from the scene's SIF, or the room walls), keeping its height above the floor. Options → "Debug: free camera" turns this off. During cutscenes (any scripted action) the camera follows the script and can't be moved, as in the original.
- Other keys: `I` inventory, `F1` help, `F5`/`F6` quick save/load, `P` debug overlays,
  Ctrl+Shift+backquote (`` ` ``) the MiniConsole (a Sheep line such as `SetFlag("X")`, or a jump such as `R25 110A`).
- On the driving map, click a location to go there. `Escape` (or the option bar's "close this interface" button) drives back to where you came from. Escape isn't in the original, which only lets you pick a location.
- Right click opens the original option bar, built from the game's own layout and art:
  - It shows the score, day and time, and the active item. Click the item to see its close-up.
  - Buttons: inventory, hints, room cameras, cinematic cameras on/off, help, options and close.
  - Hints only work on the driving map, as in the original. They flash the places where something is left to do.
  - Room cameras shows small live views of the scene's preset cameras. Click one to cut to it.
  - With cinematic cameras off, scripts don't cut the camera unless a scene forces it, conversations keep your view, and you can move the camera during cutscenes.
  - Options has the overall volume, save, restore and quit. Its advanced section has sound options (overall, effects, speech and music volume with mutes), game options (camera glide, captions, keyboard controls help), and graphic options, which open the Options panel.
  - Any key or a click outside closes it.
- The Options panel sets the display (windowed/fullscreen), aspect ratio (the display's own by default; 4:3 for the original look, with black bars instead of stretching), UI size, font, text size, mouse look speed and camera move speed.
- The Options panel has two tabs. **General** covers text (font, size), display mode, aspect ratio, UI size and camera speeds. **Advanced graphics** sets the real-time shadow resolution (2048 / 4096 / 8192) and has six experimental graphics settings: modern (real-time) character lighting, real-time character shadows, real-time prop shadows (scene objects such as furniture and trees cast them too; needs character shadows), modern water (an animated water shader with ripples, reflections and glints on the fountains and streams), screen-space ambient occlusion and generated normal maps (surface relief on objects, derived from their textures). All six are off by default, which keeps the original look.
- `F11` or `Alt+Enter` toggles fullscreen. The game renders at the screen's native resolution; the UI (verb icons, HUD, screens) scales up automatically on larger screens (2x at 1080p), or by the chosen UI size.

### Build the native helpers (optional, development only)
Not needed to run the game. `gk3_lzo_extract.exe` is only a reference for
checking `scripts/lzo.gd`; `gk3_bink_to_ogv.exe` is an alternative movie converter.

From PowerShell:

```text
cmake -S native -B native/build -DGENGINE_ROOT=D:/stuff/gengine-master
cmake --build native/build --config Release
New-Item -ItemType Directory -Force native/bin
Copy-Item native/build/Release/gk3_lzo_extract.exe native/bin/
```
