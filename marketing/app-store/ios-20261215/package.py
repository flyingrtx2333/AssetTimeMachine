"""Check both storefront sets, record hashes, then package only the ordered PNGs."""
import hashlib
import json
import struct
from pathlib import Path
from zipfile import ZipFile, ZIP_STORED

root = Path(__file__).resolve().parent
metadata = json.loads((root / "metadata.json").read_text())
locales = metadata["localizations"]
assert set(locales) == {"zh-Hans", "en-US"}
manifest = []
orders = []
for locale, strings in locales.items():
    for key, limit in {"name": 30, "subtitle": 30, "promotionalText": 170, "description": 4000, "whatsNew": 4000}.items():
        assert 0 < len(strings[key]) <= limit, (locale, key)
    assert 0 < len(strings["keywords"].encode()) <= 100
    files = sorted((root / "posters" / locale).glob("*.png"))
    assert [p.name[:3] for p in files] == [f"{n:02}-" for n in range(1, 9)]
    orders.append([p.name for p in files])
    for path in files:
        data = path.read_bytes()
        assert data.startswith(b"\x89PNG\r\n\x1a\n")
        assert struct.unpack(">IIBB", data[16:26]) == (1320, 2868, 8, 2), path
        offset = 8
        while offset < len(data):
            size, kind = struct.unpack(">I4s", data[offset:offset+8])
            assert kind != b'tRNS'
            offset += size + 12
        assert offset == len(data) and kind == b'IEND'
        manifest.append(dict(file=str(path.relative_to(root)), bytes=len(data),
                             md5=hashlib.md5(data).hexdigest(), sha256=hashlib.sha256(data).hexdigest(),
                             width=1320, height=2868, alpha=False))

assert orders[0] == orders[1] and len({item['sha256'] for item in manifest}) == 16
(root / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
archive = root.parents[2] / 'build' / f"AssetTimeMachine-{metadata['version']}-{metadata['build']}-AppStore.zip"
archive.parent.mkdir(exist_ok=True)
with ZipFile(archive, "w", ZIP_STORED) as z:
    for entry in manifest:
        path = root / entry['file']
        z.write(path, path.relative_to(root / "posters"))
with ZipFile(archive) as z:
    assert z.testzip() is None and len(z.namelist()) == 16
    for entry in manifest:
        assert hashlib.sha256(z.read(entry["file"].split("/", 1)[1])).hexdigest() == entry["sha256"]
print(f"{len(manifest)} opaque RGB PNGs, 1320 × 2868, SHA-256 verified. {archive}")
