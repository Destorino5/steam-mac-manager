"""Build update-feed metadata from the actual signed app ZIP, without reading a private key."""
import base64
import datetime
import html
from email.utils import format_datetime
from pathlib import Path
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
import zipfile

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)


def prepare(archive, public_key, signature, feed, release_notes=None):
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("Invalid update signature")
    with zipfile.ZipFile(archive) as package:
        info = plistlib.loads(package.read("Steam Mac Manager.app/Contents/Info.plist"))
    if not public_key or info.get("SUPublicEDKey") != public_key:
        raise ValueError("Build the app with this signing key before preparing its update feed")
    version = info["SMMReleaseVersion"]
    build = info["CFBundleVersion"]
    if not re.fullmatch(r"\d+\.\d+\.\d+(?:-(?:alpha|beta|rc)\.\d+)?", version) or not re.fullmatch(r"[1-9]\d{0,8}", build):
        raise ValueError("Invalid release metadata")
    if archive.name != f"SteamMacManager-{version}-arm64.zip":
        raise ValueError("Archive name does not match the bundled version")
    document = ET.parse(feed)
    channel = document.getroot().find("channel")
    if channel is None:
        raise ValueError("The existing appcast has no channel")
    for item in channel.findall("item"):
        old = item.findtext(f"{{{SPARKLE}}}version")
        if old == build:
            raise ValueError("This build number is already in the update feed. Increment BUILD_NUMBER.")
        if old is not None and int(old) > int(build):
            raise ValueError("The new build number must be higher than existing feed entries")
    item = ET.Element("item")
    ET.SubElement(item, "title").text = "Steam Mac Manager " + version
    ET.SubElement(item, "pubDate").text = format_datetime(datetime.datetime.now(datetime.timezone.utc))
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = build
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = info["LSMinimumSystemVersion"]
    if "-" in version:
        ET.SubElement(item, f"{{{SPARKLE}}}channel").text = "preview"
    url = f"https://github.com/Destorino5/steam-mac-manager/releases/download/v{version}/{archive.name}"
    release_url = f"https://github.com/Destorino5/steam-mac-manager/releases/tag/v{version}"
    notes = release_notes or "<p>See the release page for features and installation information.</p>"
    ET.SubElement(item, "description").text = notes + f'<p><a href="{html.escape(release_url, quote=True)}">Open release page</a></p>'
    ET.SubElement(item, "link").text = release_url
    ET.SubElement(item, "enclosure", {"url": url, "length": str(archive.stat().st_size), "type": "application/octet-stream",
                                      f"{{{SPARKLE}}}edSignature": signature})
    channel.append(item)
    ET.indent(document, space="  ")
    return document


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    archive = Path(sys.argv[1])
    notes = (root / "updates/release-notes.html").read_text(encoding="utf-8")
    document = prepare(archive, sys.argv[2], sys.argv[3], root / "updates/appcast.xml", notes)
    output = archive.with_suffix(".appcast.xml")
    document.write(output, encoding="utf-8", xml_declaration=True)
    print(output)
