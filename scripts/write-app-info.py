"""Write bundle metadata and validate the public updater configuration."""
import base64
from pathlib import Path
import plistlib
import re
import sys


def public_key(root):
    committed = (root / "updates/public-key.txt").read_text().strip()
    local_file = root / ".build/update-public-key.txt"
    local = local_file.read_text().strip() if local_file.exists() else ""
    if committed and local and committed != local:
        raise ValueError("The local update key differs from the project's public key.")
    value = committed or local
    if value and len(base64.b64decode(value, validate=True)) != 32:
        raise ValueError("The updater public key must be a 32-byte Ed25519 public key.")
    return value


def metadata(root):
    version = (root / "VERSION").read_text().strip()
    build = (root / "BUILD_NUMBER").read_text().strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+(?:-(?:alpha|beta|rc)\.\d+)?", version):
        raise ValueError("Invalid release version")
    if not re.fullmatch(r"[1-9]\d{0,8}", build):
        raise ValueError("BUILD_NUMBER must increase for every distributed build")
    key = public_key(root)
    if "-" not in version and not key:
        raise ValueError("A stable release requires updates/public-key.txt. Prepare the publisher's update key first.")
    ref = "release/0.2.0" if "-" in version else "main"
    info = dict(CFBundleIdentifier="io.github.destorino5.SteamMacManager", CFBundleName="Steam Mac Manager",
                CFBundleIconFile="SteamMacManager.icns", CFBundleExecutable="SteamMacManager",
                CFBundlePackageType="APPL", CFBundleShortVersionString=version.split("-")[0],
                SMMReleaseVersion=version, CFBundleVersion=build, LSMinimumSystemVersion="14.0",
                NSHighResolutionCapable=True,
                SUFeedURL=f"https://raw.githubusercontent.com/Destorino5/steam-mac-manager/{ref}/updates/appcast.xml",
                SUEnableAutomaticChecks=True, SUAutomaticallyUpdate=False, SUSendProfileInfo=False,
                SUVerifyUpdateBeforeExtraction=True, SURequireSignedFeed=True)
    if key:
        info["SUPublicEDKey"] = key
    return info


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    with Path(sys.argv[1]).open("wb") as stream:
        plistlib.dump(metadata(root), stream)
