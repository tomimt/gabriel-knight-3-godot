import os, struct
from pathlib import Path

DATA_DIR = Path(r'D:\pelit\gog\Games\Gabriel Knight 3\Data')
OUT_PATH = Path(r'd:\godot\projects\gabriel-knight-3\tools\inspect_gk3_assets_output.txt')


def read_fixed_ascii(f, length):
    data = f.read(length)
    if b'\x00' in data:
        data = data.split(b'\x00', 1)[0]
    return data.decode('ascii', errors='replace')


def read_length_prefixed_ascii(f):
    length = f.read(1)[0]
    if not length:
        return ''
    return f.read(length).decode('ascii', errors='replace')


def parse_brn_index(path):
    info = {'path': str(path), 'entries': []}
    with open(path, 'rb') as f:
        sig = f.read(8)
        if sig != b'GK3!Barn':
            return info
        f.seek(8)
        f.read(12)
        toc_offset = struct.unpack_from('<I', f.read(4), 0)[0]
        f.seek(toc_offset)
        toc_count = struct.unpack_from('<I', f.read(4), 0)[0]
        dirs = []
        data_offset = None
        for _ in range(toc_count):
            block_type = struct.unpack_from('<I', f.read(4), 0)[0]
            f.seek(f.tell() + 16)
            header_offset = struct.unpack_from('<I', f.read(4), 0)[0]
            data_offset_entry = struct.unpack_from('<I', f.read(4), 0)[0]
            if block_type == 0x44446972:
                dirs.append((header_offset, data_offset_entry))
            elif block_type == 0x44617461:
                data_offset = header_offset
        if data_offset is None:
            return info
        for header_offset, data_offset_entry in dirs:
            f.seek(header_offset)
            referenced_barn = read_fixed_ascii(f, 32)
            f.seek(f.tell() + 48)
            asset_count = struct.unpack_from('<I', f.read(4), 0)[0]
            f.seek(data_offset_entry)
            for _ in range(asset_count):
                asset_size = struct.unpack_from('<I', f.read(4), 0)[0]
                asset_offset = struct.unpack_from('<I', f.read(4), 0)[0]
                f.seek(f.tell() + 5)
                compression = f.read(1)[0]
                asset_name = read_length_prefixed_ascii(f)
                f.read(1)
                if not asset_name:
                    continue
                absolute_offset = data_offset + asset_offset
                info['entries'].append((asset_name, absolute_offset, asset_size, compression, referenced_barn))
    return info


def read_asset(brn_path, entry):
    name, offset, size, compression, ref = entry
    with open(brn_path, 'rb') as f:
        f.seek(offset)
        return f.read(size)


lines = []
for brn_path in sorted(DATA_DIR.glob('*.brn')):
    info = parse_brn_index(brn_path)
    names = [e[0].upper() for e in info['entries']]
    if any(name in names for name in ['CD1.SIF', 'CD1102P.SIF', 'CD1_A.SCN']):
        lines.append(f'ARCHIVE {brn_path.name} entries {len(info["entries"])}')
        for entry in info['entries']:
            name = entry[0]
            upper = name.upper()
            if upper in {'CD1.SIF', 'CD1102P.SIF', 'CD1_A.SCN'} or ('CD1' in upper and upper.endswith(('.SIF', '.SCN'))):
                lines.append(f'  FOUND {name}')
                data = read_asset(brn_path, entry)
                text = data.decode('latin1', errors='replace')
                lines.append(text[:2400])
                lines.append('---')

OUT_PATH.write_text('\n'.join(lines), encoding='utf-8')
print(f'wrote {OUT_PATH}')
