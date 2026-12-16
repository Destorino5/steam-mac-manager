"""Verify the actual import allowlist and the identities shared with manager recovery."""
import hashlib
import pathlib
import re
import struct
import subprocess
import sys
import tempfile
import zipfile

archive = pathlib.Path(sys.argv[1]).resolve()
helper = pathlib.Path("Helpers/ComponentPackage.swift").read_text()
identity = pathlib.Path("Sources/NotProtonComponents.swift").read_text()
catalog = pathlib.Path("Sources/Catalog.swift").read_text()
digest = hashlib.sha256(archive.read_bytes()).hexdigest()
assert digest in identity and "sha256:" + digest in catalog
bundle = "NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle"
resources = bundle + "/Contents/Resources/"
with tempfile.TemporaryDirectory() as tmp, zipfile.ZipFile(archive) as package:
    manifest = pathlib.Path("Resources/adapter/crossover-components.tsv").read_bytes()
    assert hashlib.sha256(manifest).hexdigest() in helper
    members = [bundle + "/" + row.split("\t")[1] for row in manifest.decode().splitlines()]
    subprocess.run(["unzip", "-qo", str(archive), *members, "-d", tmp], check=True)
    folder = pathlib.Path(tmp, bundle)
    expected = dict(line.split("\t")[::-1] for line in manifest.decode().splitlines())
    actual = {p.relative_to(folder).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in folder.rglob("*") if p.is_file()}
    assert actual == expected
    part = pathlib.Path(tmp, resources)
    assert not list(pathlib.Path(tmp).rglob("notproton.dylib"))
    assert not list(pathlib.Path(tmp).rglob("steam_osx"))
    assert sorted(p.name for p in (part / "payload").iterdir()) == ["appinfo", "bridge", "fonts", "iconmaker", "overlay-shim.dylib", "ownlaunch", "plugin-host.dylib", "run"]
    assert len(list((part / "payload/bridge").glob("*"))) == 6
    assert len(list(part.glob("detour*.bin"))) == 25
    assert len([r for r in (part / "valve-packages.manifest").read_text().splitlines() if r.startswith("file ")]) == 10
    dylib = package.read(resources + "payload/notproton.dylib")
    for index in range(struct.unpack_from(">I", dylib, 4)[0]):
        cpu, _, offset, _, _ = struct.unpack_from(">IIIII", dylib, 8 + index * 20)
        if cpu == 0x0100000C:
            pos = offset + 32
            for _ in range(struct.unpack_from("<I", dylib, offset + 16)[0]):
                cmd, size = struct.unpack_from("<II", dylib, pos)
                if cmd == 27:
                    uuid = dylib[pos+8:pos+24]
                    break
                pos += size
            break
    recorded = re.search(r'let released = Data\(\[(.*?)\]\)', pathlib.Path("Sources/Integration.swift").read_text())[1]
    assert bytes(int(value, 16) for value in recorded.split(", ")) == uuid
print("PASS official NotProton ZIP digest, pinned local reuse manifest, six bridge inputs, 25 support resources, ten Valve file records, stock provider UUID and exclusion of the Steam patch")
