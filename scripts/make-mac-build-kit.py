"""Assemble an offline source kit using verified provider and helper inputs from a built app."""
import argparse
import hashlib
import io
import json
import shutil
import subprocess
import tempfile
from pathlib import Path
import tarfile
import zipfile


root = Path(__file__).resolve().parents[1]
version = (root / "VERSION").read_text().strip()
folder = f"SteamMacManager-{version}-MacBuildKit"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app_zip", nargs="?", type=Path, default=root / "dist" / f"SteamMacManager-{version}-arm64.zip")
parser.add_argument("--output-dir", type=Path, default=root / "dist")
parser.add_argument("--rebuild-provider", type=Path, metavar="CMAKE_WHEEL",
                    help="Use the verified alpha.13 app as a source donor and bundle CMake to rebuild the changed provider offline.")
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


def rebuild_source(data):
    # Reconstruct the exact upstream files from the previously shipped source before applying this revision.
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
            archive.extractall(work, filter="data")
        for reverse, patch in [(True, work / "smm/Provider/manager.patch"), (False, root / "Provider/manager.patch")]:
            with patch.open("rb") as stream:
                subprocess.run(["patch", "-s", "--fuzz=0", "-p1", "-R" if reverse else "-N"], cwd=work, stdin=stream, check=True)
        header = "#define SMM_HADRON_OPTIONS " + json.dumps((root / "Provider/hadron-options.js").read_text()) + chr(10)
        (work / "dylib/feats/smm_hadron_options.h").write_text(header)
        for path in sorted((root / "Provider").glob("*")) + [root / "scripts/prepare-provider.sh"]:
            shutil.copyfile(path, work / "smm" / path.relative_to(root))
        result = io.BytesIO()
        with tarfile.open(fileobj=result, mode="w:gz") as archive:
            for path in sorted(work.iterdir()):
                archive.add(path, arcname=path.name)
        return result.getvalue()


def include_cmake(package, wheel):
    # Universal macOS binaries from the official PyPI cmake 3.31.6 wheel.
    expected = "da9d4fd9abd571fd016ddb27da0428b10277010b23bb21e3678f8b9e96e1686e"
    if hashlib.sha256(wheel.read_bytes()).hexdigest() != expected:
        raise ValueError("The CMake wheel does not match the pinned macOS distribution.")
    with zipfile.ZipFile(wheel) as archive:
        for entry in archive.infolist():
            name = entry.filename
            if entry.is_dir():
                continue
            if name == "cmake/data/bin/cmake" or name.startswith(("cmake/data/share/cmake-3.31/", "cmake/data/doc/")):
                dest = name.removeprefix("cmake/data/")
            elif ".dist-info/licenses/" in name:
                dest = "licenses/" + name.split(".dist-info/licenses/")[1]
            else:
                continue
            write_entry(package, ".build/kit-cmake/" + dest, archive.read(entry), 0o755 if dest == "bin/cmake" else 0o644)


def write_entry(package, path, data, mode=0o644):
    entry = zipfile.ZipInfo(f"{folder}/{path}")
    entry.create_system = 3
    entry.external_attr = (0o100000 | mode) << 16
    package.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)


helpers = [
    ("CrossOverImporter", "crossover-import-source", "build-crossover-importer.sh", ["original/LICENSE", "original/NOTICE"]),
    ("BridgeplaySetup", "bridgeplay-source", "build-bridgeplay-helper.sh", ["LICENSE", "NOTICE"]),
]
inputs = [root / name for name in ["Build-for-My-Mac.command", "Prepare-Update-Key.command", "Sign-Update.command", "README.md", "VERSION", "BUILD_NUMBER"]]
inputs.extend(root / "tests" / name for name in ["CoreChecks.swift", "HoloCureSaveChecks.swift", "LocalSaveChecks.swift", "ManagerFeatureChecks.swift", "GameSettingsChecks.swift", "StorageChecks.swift", "test-manager-features.sh", "test-update-packaging.py"])
for directory in ["Helpers", "Provider", "Resources", "Sources", "scripts", "updates"]:
    inputs.extend(p for p in (root / directory).rglob("*") if p.is_file() and "__pycache__" not in p.parts)

staging = out.with_suffix(".tmp")
try:
    with zipfile.ZipFile(args.app_zip) as release, zipfile.ZipFile(staging, "w", zipfile.ZIP_DEFLATED) as package:
        for path in sorted(inputs):
            package.write(path, folder + "/" + str(path.relative_to(root)))
        sparkle = root / ".build/Sparkle-2.10.1.tar.xz"
        if hashlib.sha256(sparkle.read_bytes()).hexdigest() != "1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27":
            raise ValueError("Sparkle does not match the pinned release. Run scripts/prepare-sparkle.sh first.")
        write_entry(package, ".build/" + sparkle.name, sparkle.read_bytes())
        data = release.read(provider + "source.tar.gz")
        if args.rebuild_provider:
            if hashlib.sha256(args.app_zip.read_bytes()).hexdigest() != "9c1b14b9dceff7b016dd7233d20ac15971a3210541a567cc748189cdf10a3c17":
                raise ValueError("Rebuilding requires the verified alpha.13 Apple Silicon ZIP.")
            write_entry(package, ".build/provider-input.tar.gz", rebuild_source(data))
            include_cmake(package, args.rebuild_provider)
        else:
            source, raw_launcher = provider_source(data)
            write_entry(package, ".build/steam-provider/source.tar.gz", source)
            for name in ["COPYING", "NOTICE.md", "profile.json", "notproton.dylib"]:
                write_entry(package, ".build/steam-provider/" + name, release.read(provider + name),
                            0o755 if name == "notproton.dylib" else 0o644)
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
