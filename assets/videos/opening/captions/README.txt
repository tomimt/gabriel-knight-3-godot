Place cinematic caption sidecar files here.

Supported formats:
- .srt (recommended)
- .txt (custom format: start|end|text)
- .yak (best-effort parser for CAPTION/SPEAKERCAPTION frame lines)

Resolution order:
1) caption path from config/opening_cinematics.cfg
2) auto-detected by clip stem in this folder
3) auto-detected by clip stem in DataDir
4) if caption path ends with .yak and no file exists, startup attempts BRN asset lookup via asset_loader

Note:
- `intro.bik` does not ship with a matching intro `.yak`/`.srt` subtitle track in tested GK3 data sets.
- `intro.srt` currently contains a placeholder notice until a verified transcript is available.
