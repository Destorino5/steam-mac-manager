"""Assemble an offline source kit using verified provider and helper inputs from a built app."""
import argparse
import hashlib
import io
from pathlib import Path
import tarfile
import zipfile


root = Path(__file__).resolve().parents[1]
version = (root / "VERSION").read_text().strip()
folder = f"SteamMacManager-{version}-MacBuildKit"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app_zip", nargs="?", type=Path, default=root / "dist" / f"SteamMacManager-{version}-arm64.zip")
parser.add_argument("--output-dir", type=Path, default=root / "dist")
args = parser.parse_args()
args.output_dir.mkdir(parents=True, exist_ok=True)
out = args.output_dir / (folder + ".zip")
resources = "Steam Mac Manager.app/Contents/Resources/"
provider = resources + "adapter/steam-provider/"


def tar_bytes(archive, name):
    stream = archive.extractfile(name)
    if stream is None:
        raise ValueError(f"Missing source file {name}")
    return stream.read()


def require_source(archive, member, path):
    if tar_bytes(archive, member) != (root / path).read_bytes():
        raise ValueError(f"The app was built from a different {path}. Use the matching Apple Silicon ZIP.")


def provider_source(data):
    # This shell patch is applied by package.sh after compilation. The dylib's
    # source and build inputs must still match before reusing the native provider.
    patch = root / "Provider/crossover-prefix.patch"
    member = "smm/Provider/" + patch.name
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
        require_source(archive, "smm/scripts/prepare-provider.sh", "scripts/prepare-provider.sh")
        for path in sorted((root / "Provider").glob("*")):
            if path != patch:
                require_source(archive, "smm/Provider/" + path.name, path)
        launcher = tar_bytes(archive, "dylib/feats/compat_run.sh")
        updated = patch.read_bytes()
        if tar_bytes(archive, member) == updated:
            return data, launcher
        result = io.BytesIO()
        with tarfile.open(fileobj=result, mode="w:gz") as output:
            for entry in archive:
                if entry.name == member:
                    entry.size = len(updated)
                    output.addfile(entry, io.BytesIO(updated))
                else:
                    output.addfile(entry, archive.extractfile(entry) if entry.isfile() else None)
        return result.getvalue(), launcher


def write_entry(package, path, data, mode=0o644):
    entry = zipfile.ZipInfo(f"{folder}/{path}")
    entry.create_system = 3
    entry.external_attr = (0o100000 | mode) << 16
    package.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)


helpers = [
    ("CrossOverImporter", "crossover-import-source", "build-crossover-importer.sh", ["original/LICENSE", "original/NOTICE"]),
    ("BridgeplaySetup", "bridgeplay-source", "build-bridgeplay-helper.sh", ["LICENSE", "NOTICE"]),
]
inputs = [root / name for name in ["Build-for-My-Mac.command", "README.md", "VERSION", f"releases/v{version}.md"]]
inputs.extend(root / "tests" / name for name in ["CoreChecks.swift", "HoloCureSaveChecks.swift", "LocalSaveChecks.swift"])
for directory in ["Helpers", "Provider", "Resources", "Sources", "scripts"]:
    inputs.extend(p for p in (root / directory).rglob("*") if p.is_file() and "__pycache__" not in p.parts)

staging = out.with_suffix(".tmp")
try:
    with zipfile.ZipFile(args.app_zip) as release, zipfile.ZipFile(staging, "w", zipfile.ZIP_DEFLATED) as package:
        for path in sorted(inputs):
            package.write(path, folder + "/" + str(path.relative_to(root)))
        source, raw_launcher = provider_source(release.read(provider + "source.tar.gz"))
        write_entry(package, ".build/steam-provider/source.tar.gz", source)
        for name in ["COPYING", "NOTICE.md", "profile.json", "notproton.dylib"]:
            write_entry(package, ".build/steam-provider/" + name, release.read(provider + name),
                        0o755 if name == "notproton.dylib" else 0o644)
        # package.sh applies the SMM prefix changes to this original exactly once.
        write_entry(package, ".build/steam-provider/crossover-run", raw_launcher, 0o755)
        for helper, directory, script, notices in helpers:
            with tarfile.open(fileobj=io.BytesIO(release.read(resources + helper + "-source.tar.gz")), mode="r:gz") as archive:
                require_source(archive, "selected/" + helper + ".swift", "Helpers/" + helper + ".swift")
                require_source(archive, script, "scripts/" + script)
                selected = [name for name in archive.getnames() if Path(name).parent == Path("selected") and name.endswith(".swift")]
                for name in selected + notices + [script]:
                    write_entry(package, ".build/" + directory + "/" + name, tar_bytes(archive, name))
    staging.replace(out)
finally:
    if staging.exists():
        staging.unlink()
digest = hashlib.sha256(out.read_bytes()).hexdigest()
out.with_suffix(".zip.sha256").write_text(digest + "  " + out.name + "\n")
print(out.name, digest)
