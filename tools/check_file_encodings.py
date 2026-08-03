from pathlib import Path

files = [
    Path(r"d:/godot/projects/gabriel-knight-3/scripts/asset_loader.gd"),
    Path(r"d:/godot/projects/gabriel-knight-3/scripts/interpreter.gd"),
    Path(r"d:/godot/projects/gabriel-knight-3/scripts/inspect_gk3_data.gd"),
    Path(r"d:/godot/projects/gabriel-knight-3/.vscode/settings.json"),
]

for p in files:
    b = p.read_bytes()
    if b.startswith(b"\xef\xbb\xbf"):
        bom = "utf-8-sig"
    elif b.startswith(b"\xff\xfe"):
        bom = "utf-16-le"
    elif b.startswith(b"\xfe\xff"):
        bom = "utf-16-be"
    else:
        bom = "none"
    try:
        b.decode("utf-8")
        dec = "utf-8-decodable"
    except UnicodeDecodeError as e:
        dec = f"utf-8-decode-fail:{e}"
    print(f"{p.name}\tbom={bom}\t{dec}\tcontains-nul={b'\x00' in b}")
