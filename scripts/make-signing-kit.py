"""Prepare a compiled release and the local-Keychain update-signing tools."""
import argparse
import base64
import hashlib
import importlib.util
from pathlib import Path
import plistlib
import zipfile

SPARKLE_DIGEST = "1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"


def validate_archive(root, archive):
    spec = importlib.util.spec_from_file_location("app_info", Path(__file__).with_name("write-app-info.py"))
    metadata = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(metadata)
    expected = metadata.metadata(root)
    version = expected["SMMReleaseVersion"]
    if archive.name != f"SteamMacManager-{version}-arm64.zip":
        raise ValueError("The archive filename does not match this release")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    checksum = archive.with_suffix(".zip.sha256")
    if checksum.read_text().split() != [digest, archive.name]:
        raise ValueError("The release checksum does not match its archive")
    with zipfile.ZipFile(archive) as package:
        if package.testzip() is not None:
            raise ValueError("The app archive is damaged")
        info = plistlib.loads(package.read("Steam Mac Manager.app/Contents/Info.plist"))
    for key in ["CFBundleIdentifier", "SMMReleaseVersion", "CFBundleVersion", "SUPublicEDKey", "SUFeedURL",
                "SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction"]:
        if not expected.get(key) or info.get(key) != expected[key]:
            raise ValueError("The app's " + key + " differs from this release")
    if len(base64.b64decode(info["SUPublicEDKey"], validate=True)) != 32:
        raise ValueError("Missing publisher public key")
    return version, checksum


def make_kit(root, archive, output):
    version, checksum = validate_archive(root, archive)
    sparkle = root / ".build/Sparkle-2.10.1.tar.xz"
    if hashlib.sha256(sparkle.read_bytes()).hexdigest() != SPARKLE_DIGEST:
        raise ValueError("Run scripts/prepare-sparkle.sh to obtain the pinned Sparkle tools")
    folder = f"SteamMacManager-{version}-SigningKit"
    output.mkdir(parents=True, exist_ok=True)
    destination = output / (folder + ".zip")
    inputs = [sparkle] + [root / name for name in (
        "Sign-Update.command", "VERSION", "BUILD_NUMBER", "scripts/prepare-sparkle.sh", "scripts/prepare-update.py",
        "updates/public-key.txt", "updates/appcast.xml", "updates/release-notes.html")]
    instructions = f"""Steam Mac Manager {version} — release signing

The compiled app ZIP, checksum and pinned Sparkle tools are included.
Use the Mac where you created the Steam Mac Manager update key.

1. Double-click Sign-Update.command. Allow access to the existing SMM Keychain
   entry if prompted. If macOS blocks the command, use System Settings >
   Privacy & Security > Open Anyway.
2. Return dist/SteamMacManager-{version}-arm64.appcast.xml. This one file
   contains both the archive signature and the signed update feed.
3. Keep the bundled app ZIP unchanged. Do not edit the XML after signing.

No rebuild is needed. The private key stays in your Keychain; never send it.
This signs SMM's updates, not an Apple Developer certificate. No Apple Developer
membership is needed, and the app's initial Open Anyway requirement remains.
Signing does not publish anything; the draft release and feed are finalized
only after the returned signatures have been checked against this exact ZIP.
"""
    staged = destination.with_suffix(".tmp")
    try:
        with zipfile.ZipFile(staged, "w", zipfile.ZIP_DEFLATED) as package:
            for path in inputs:
                package.write(path, folder + "/" + str(path.relative_to(root)))
            for path in [archive, checksum]:
                package.write(path, folder + "/dist/" + path.name)
            package.writestr(folder + "/READ-ME-FIRST.txt", instructions)
        staged.replace(destination)
    finally:
        if staged.exists():
            staged.unlink()
    digest = hashlib.sha256(destination.read_bytes()).hexdigest()
    destination.with_suffix(".zip.sha256").write_text(digest + "  " + destination.name + "\n")
    return destination


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    version = (root / "VERSION").read_text().strip()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", nargs="?", type=Path, default=root / "dist" / f"SteamMacManager-{version}-arm64.zip")
    parser.add_argument("--output-dir", type=Path, default=root / "dist")
    args = parser.parse_args()
    print(make_kit(root, args.archive, args.output_dir))
