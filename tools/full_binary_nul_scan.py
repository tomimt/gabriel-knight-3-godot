from pathlib import Path

ROOT = Path(r"d:/godot/projects/gabriel-knight-3")
SKIP_DIRS = {".git", "native/build", "native/bin"}

issues = []
for path in ROOT.rglob("*"):
    if not path.is_file():
        continue
    rel = path.relative_to(ROOT).as_posix()
    if any(rel == d or rel.startswith(d + "/") for d in SKIP_DIRS):
        continue
    try:
        data = path.read_bytes()
    except Exception:
        continue
    if b"\x00" in data:
        issues.append(path.as_posix())

if issues:
    for p in issues:
        print(p)
else:
    print("No files with NUL bytes found in scanned project tree.")
