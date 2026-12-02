#!/bin/sh
# One-time older app for the first signed-update test. Same executable, new bundle signature.
set -eu
cd "$(dirname "$0")/.."
if [ "$(cat VERSION)" != 0.2.0-alpha.3 ]; then
    echo 'Initial alpha 2 update starter is only prepared alongside alpha 3.'
    exit 0
fi
test "$(cat BUILD_NUMBER)" = 200003
archive=SteamMacManager-0.2.0-alpha.3-arm64.zip
(cd dist && shasum -a 256 -c "$archive.sha256")
work=$(mktemp -d "$PWD/.build/update-starter.XXXXXX")
trap 'rm -rf "$work"' EXIT
/usr/bin/ditto -x -k "dist/$archive" "$work"
app="$work/Steam Mac Manager.app"
/usr/bin/codesign --verify --deep --strict "$app"
python3 - "$app/Contents/Info.plist" <<'PY'
import base64
from pathlib import Path
import plistlib
import sys

path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
key = Path('updates/public-key.txt').read_text().strip()
assert len(base64.b64decode(key, validate=True)) == 32
assert info['SUPublicEDKey'] == key
assert info['SMMReleaseVersion'] == '0.2.0-alpha.3' and info['CFBundleVersion'] == '200003'
assert info['SURequireSignedFeed'] and info['SUVerifyUpdateBeforeExtraction']
info['SMMReleaseVersion'] = '0.2.0-alpha.2'
info['CFBundleVersion'] = '200002'
path.write_bytes(plistlib.dumps(info))
PY
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"
starter=SteamMacManager-0.2.0-alpha.2-arm64.zip
/usr/bin/ditto -c -k --keepParent "$app" "$work/$starter"
mv "$work/$starter" "dist/$starter"
(cd dist && shasum -a 256 "$starter" > "$starter.sha256")
echo 'Verified alpha 2 starter and alpha 3 update target.'
