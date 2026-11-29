#!/usr/bin/env python3
"""Package the pinned Create native source for ShulkDS/Starling file import.

This is an import-format package, not a compiled or compatibility-tested port.
The native engine embeds its own content and fallback textures.
"""
import hashlib
import json
from pathlib import Path
import tomllib
import zipfile

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "mixins" / "create"
LIMIT = 64 << 20


def put_archive(target, files):
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, data in sorted(files.items()):
            info = zipfile.ZipInfo(name, (2026, 11, 3, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, data)
    with zipfile.ZipFile(target) as archive:
        assert archive.testzip() is None
        assert set(archive.namelist()) == set(files)
        assert len(archive.namelist()) == len(files)
    print(f"{target.name}: {target.stat().st_size:,} bytes")


def main():
    manifest = json.loads((ROOT / "horizon-native.json").read_text())
    pins = json.loads((ROOT / "compatibility.json").read_text())
    mixin = tomllib.loads((NATIVE / "horizon-mixin.toml").read_text())
    assert manifest["schema"] == 1 and manifest["id"] == "create"
    assert manifest["horizon"] == pins["horizon_revision"]
    assert manifest["mixins"] == pins["horizon_mixins_revision"]
    assert mixin["mod"]["id"] == manifest["id"]
    assert mixin["mod"]["version"] == manifest["version"]
    assert mixin["compatibility"]["horizon_revision"] == manifest["horizon"]
    files = {"horizon-native.json": (ROOT / "horizon-native.json").read_bytes()}
    for path in sorted(NATIVE.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink: {path}")
        if not path.is_file():
            continue
        rel = path.relative_to(NATIVE)
        parts = rel.parts
        data = (len(parts) >= 2 and parts[0] == "data") or (
            len(parts) >= 3 and parts[1] == "data"
        )
        text = len(parts) <= 2 and (
            rel.name.startswith(("README", "LICENSE", "LICENCE", "COPYING", "NOTICE"))
            or rel.name == ".gitignore"
        )
        if path.suffix in {".rs", ".toml"} or data or text:
            files["mixins/create/" + rel.as_posix()] = path.read_bytes()
    assert "mixins/create/data/content.json" in files
    assert "mixins/create/data/textures.zip" in files
    assert len(files) <= 512 and sum(map(len, files.values())) <= LIMIT
    out = ROOT / "dist" / "shulkds"
    out.mkdir(parents=True, exist_ok=True)
    stem = f"create-{manifest['version']}-native"
    starling = out / f"{stem}.starling"
    put_archive(starling, files)
    hnmod = out / f"{stem}.hnmod"
    hnmod.write_bytes(starling.read_bytes())
    checksums = [
        f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}"
        for p in (starling, hnmod)
    ]
    (out / "SHA256SUMS.txt").write_text("\n".join(checksums) + "\n")
    print("Archive layout and pinned source checked; native compilation is not tested.")


if __name__ == "__main__":
    main()
