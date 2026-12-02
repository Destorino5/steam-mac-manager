"""Package the first updater test pair and local-Keychain signing tools; never reads a private key."""
import base64
import hashlib
from pathlib import Path
import plistlib
import struct
import zipfile

root = Path(__file__).resolve().parents[1]
folder = 'SteamMacManager-0.2.0-UpdateTestKit'
out = root / 'dist' / (folder + '.zip')
key = (root / 'updates/public-key.txt').read_text().strip()
assert len(base64.b64decode(key, validate=True)) == 32
assert (root / 'VERSION').read_text().strip() == '0.2.0-alpha.3'
assert (root / 'BUILD_NUMBER').read_text().strip() == '200003'
apps = []
executable_digest = None


def compiled_code_digest(data):
    # Re-signing embeds a different signature in the Mach-O. Compare all other
    # bytes; the same-width metadata versions keep the signature layout equal.
    assert data[:4] == b'\xcf\xfa\xed\xfe', 'Expected a thin little-endian 64-bit Mach-O'
    commands = struct.unpack_from('<I', data, 16)[0]
    position = 32
    for _ in range(commands):
        command, size = struct.unpack_from('<II', data, position)
        assert size >= 8 and position + size <= len(data)
        if command == 0x1D:  # LC_CODE_SIGNATURE
            start, length = struct.unpack_from('<II', data, position + 8)
            assert start >= position + size and start + length == len(data)
            return hashlib.sha256(data[:start]).hexdigest()
        position += size
    raise ValueError('The app executable has no embedded code signature')


for number in (2, 3):
    path = root / 'dist' / f'SteamMacManager-0.2.0-alpha.{number}-arm64.zip'
    checksum = path.with_suffix('.zip.sha256')
    digest, name = checksum.read_text().strip().split()
    assert name == path.name and hashlib.sha256(path.read_bytes()).hexdigest() == digest
    with zipfile.ZipFile(path) as package:
        assert package.testzip() is None
        info = plistlib.loads(package.read('Steam Mac Manager.app/Contents/Info.plist'))
        assert info['SMMReleaseVersion'] == f'0.2.0-alpha.{number}'
        assert info['CFBundleVersion'] == str(200000 + number)
        assert info['SUPublicEDKey'] == key
        assert info['SURequireSignedFeed'] and info['SUVerifyUpdateBeforeExtraction']
        digest = compiled_code_digest(package.read('Steam Mac Manager.app/Contents/MacOS/SteamMacManager'))
        assert executable_digest is None or executable_digest == digest
        executable_digest = digest
    apps.extend([path, checksum])
sparkle = root / '.build/Sparkle-2.10.1.tar.xz'
assert hashlib.sha256(sparkle.read_bytes()).hexdigest() == '1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27'
files = apps + [sparkle] + [root / name for name in (
    'Sign-Update.command', 'VERSION', 'BUILD_NUMBER', 'scripts/prepare-sparkle.sh',
    'scripts/prepare-update.py', 'updates/public-key.txt', 'updates/appcast.xml',
    'updates/release-notes.html', 'docs/0.2.0-development.md')]
readme = '''Steam Mac Manager 0.2.0 — first signed-update test

The compiled app archives and Sparkle tools are included. Do not rebuild them.

1. Double-click Sign-Update.command on the Mac where you prepared the update key.
   macOS may ask permission to open the script and access the SMM Keychain entry.
   If blocked, use System Settings > Privacy & Security > Open Anyway.
2. Return dist/SteamMacManager-0.2.0-alpha.3-arm64.appcast.xml.
   It contains both the archive signature and the signed update feed.
   The private key stays in your Keychain. Do not edit the XML after signing.
3. Keep the alpha 2 ZIP for the test. After the signed feed has been published,
   install that starter app in Applications, then use its update controls to
   update to alpha 3. Both ZIPs are in dist; only install alpha 2 manually.

There is no Apple Developer membership requirement. The initial Open Anyway
instructions still apply. The feed is not active until the signed XML is
published. Detailed criteria are in docs/0.2.0-development.md.
'''
staging = out.with_suffix('.tmp')
try:
    with zipfile.ZipFile(staging, 'w', zipfile.ZIP_DEFLATED) as package:
        for path in files:
            package.write(path, folder + '/' + str(path.relative_to(root)))
        package.writestr(folder + '/READ-ME-FIRST.txt', readme)
    staging.replace(out)
finally:
    if staging.exists():
        staging.unlink()
digest = hashlib.sha256(out.read_bytes()).hexdigest()
out.with_suffix('.zip.sha256').write_text(digest + '  ' + out.name + '\n')
print(out.name, digest)
