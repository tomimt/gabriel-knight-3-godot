# Gabriel Knight 3 Godot Interpreter (Prototype)

This project is a starting point to load and render the classic **Gabriel Knight 3** content inside Godot.

## Workflow
1. Set `DataDir` in `config/gabriel_knight_3_paths.cfg` to point to GOG installation `Data` folder.
2. Run `scenes/main.tscn`.
3. In `scripts/interpreter.gd`, call `load_game_folder(path)` then `replace_texture(model_path, texture_path)`.

## Structure
- `scenes/` : main UI/game scenes
- `scripts/` : core interpreter + asset management
- `assets/` : placeholder models/textures
- `config/` : path and replacement config

## Notes
- `asset_loader.gd` reads the documented GK3 Barn TOC structure and indexes the original archives.
- `find_asset()`, `read_asset()`, and `extract_asset()` provide name-based access using deterministic archive priority.
- Uncompressed resources can currently be read or extracted directly.
- GK3's compact RGB565 texture format is decoded into a Godot `Image` and applied to the BSP preview material.
- Magenta-like texture pixels use GK3's alpha-test transparency rule and are decoded as fully transparent RGBA pixels; BSP materials use alpha scissor rendering.
- Native `NECS` BSP scene geometry is decoded into a Godot `ArrayMesh` preview without materials or lightmaps.
- BSP surface texture names are retained, extensionless names resolve against GK3 texture extensions, and the first 32 unique textures are cached for the initial preview.
- Godot's 256-surface mesh limit is respected; surfaces beyond that limit are currently grouped into the final mesh surface.
- BSP ambient-light probes are converted to up to 64 Godot `OmniLight3D` nodes. Their current warm fallback color will be replaced with lightmap-derived colors when `.MUL` decoding is added.
- The scene sun uses `DirectionalLight3D` with four-split cascaded shadows; BSP ambient probes remain shadowless `OmniLight3D` nodes for performance.
- The first playable resource state is identified as location `CD1` at timeblock `102P`, using `CD1.SIF`, `CD1102P.SIF`, and `CD1_A.SCN`. Actor placement and Sheep logic are not yet executed.
- `CD1_A.SCN` skybox definitions are parsed into a camera-centered six-face skybox with GK3's orientation corrections; the current CD1 data decodes 5 of 6 faces.
- The original skybox images are LDR, not HDRI, but they are still suitable as the visible background. They should not be used as HDR reflection or image-based lighting sources; Godot's separate ambient environment and directional sun provide scene lighting.
- CD1 SIF-to-STK soundtrack resolution is implemented. The current preferred track is `2MENFOLLOW.WAV`, whose original codec is not supported by the in-memory Godot WAV decoder yet; an FFmpeg/native audio bridge is still needed for full original music playback.
- Type-2 LZO assets use the standalone `native/bin/gk3_lzo_extract.exe` bridge built from G-Engine's minilzo source.
- Additional native GK3 format decoders are the next steps.

### Camera controls

- Click the game window or press Enter to capture the mouse.
- `WASD` moves the camera.
- Mouse movement looks around.
- Hold `Shift` to move faster.
- `Space` and `Ctrl` move vertically.
- Press `Escape` to release the mouse.

### Build the LZO bridge

From PowerShell:

```text
cmake -S native -B native/build -DGENGINE_ROOT=D:/stuff/gengine-master
cmake --build native/build --config Release
New-Item -ItemType Directory -Force native/bin
Copy-Item native/build/Release/gk3_lzo_extract.exe native/bin/
```
