"""Assemble the offline alpha.10 build kit from the released alpha.9 provider and exact importer source."""
import hashlib
from pathlib import Path
import subprocess
import sys
import zipfile

root = Path(__file__).resolve().parents[1]
previous = Path(sys.argv[1])
expected = "1eebb4d0f2bd1fd7d208f1db5014f563f12e9aededbdd060fb08a40aefbb3a0b"
if hashlib.sha256(previous.read_bytes()).hexdigest() != expected:
    sys.exit("Expected the published alpha.9 Apple Silicon ZIP.")
subprocess.run(["sh", "scripts/build-crossover-importer.sh", "-", "--sources"], cwd=root, check=True)
version = (root / "VERSION").read_text().strip()
folder = f"SteamMacManager-{version}-MacBuildKit"
out = root / "dist" / (folder + ".zip")
out.parent.mkdir(exist_ok=True)
source = root / ".build/crossover-import-source"
inputs = [root / name for name in ["Build-for-My-Mac.command", "README.md", "VERSION", f"releases/v{version}.md"]]
for directory in ["Helpers", "Provider", "Resources", "Sources", "scripts"]:
    inputs.extend(p for p in (root / directory).rglob("*") if p.is_file() and "__pycache__" not in p.parts)
inputs.extend((source / "selected").glob("*.swift"))
inputs.extend(source / name for name in ["build-crossover-importer.sh", "original/LICENSE", "original/NOTICE"])
provider = "Steam Mac Manager.app/Contents/Resources/adapter/steam-provider/"
with zipfile.ZipFile(previous) as release, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as package:
    for path in sorted(inputs):
        package.write(path, folder + "/" + str(path.relative_to(root)))
    for name in ["COPYING", "NOTICE.md", "source.tar.gz", "crossover-run", "profile.json", "notproton.dylib"]:
        info = zipfile.ZipInfo(folder + "/.build/steam-provider/" + name)
        info.create_system = 3
        info.external_attr = release.getinfo(provider + name).external_attr
        package.writestr(info, release.read(provider + name), compress_type=zipfile.ZIP_DEFLATED)
digest = hashlib.sha256(out.read_bytes()).hexdigest()
out.with_suffix(".zip.sha256").write_text(digest + "  " + out.name + "\n")
print(out.name, digest)
