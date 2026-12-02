"""Verify the exact alpha 2/3 update-test assets without access to a private key.

Uses OpenSSL's Ed25519 verifier. Feed framing follows Sparkle 2.10.1's
SPUExtractSignedFeed.m; both feed bytes and archive bytes are authenticated.
"""
import base64
import hashlib
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zipfile

EXPECTED = {
    'SteamMacManager-0.2.0-alpha.2-arm64.zip': '94abe95075591c585e3fd219767de1aad020c77062af4355490a8260530e3e4d',
    'SteamMacManager-0.2.0-alpha.3-arm64.zip': '7ffc39a2f55d75c9f262c634f75a35c05a8bdf3f838b47ac36d8620455f5d2bd',
}
FEED_SHA256 = '75d219fab61958c427ef1edd9112ad475a2150418791c477c73928c3d2902a1a'
NAMESPACE = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_signature(public, signature, data):
    signature = base64.b64decode(signature, validate=True)
    require(len(public) == 32 and len(signature) == 64, 'Invalid Ed25519 key or signature length')
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        # RFC 8410 SubjectPublicKeyInfo: Ed25519 OID and 32-byte public key.
        (work / 'key.der').write_bytes(bytes.fromhex('302a300506032b6570032100') + public)
        (work / 'signature').write_bytes(signature)
        (work / 'data').write_bytes(data)
        subprocess.run(['openssl', 'pkeyutl', '-verify', '-pubin', '-inkey', str(work / 'key.der'),
                        '-keyform', 'DER', '-rawin', '-in', str(work / 'data'),
                        '-sigfile', str(work / 'signature')], check=True, capture_output=True)


def verify(feed, directory, key_file):
    public_text = key_file.read_text().strip()
    public = base64.b64decode(public_text, validate=True)
    for name, digest in EXPECTED.items():
        archive = directory / name
        require(hashlib.sha256(archive.read_bytes()).hexdigest() == digest, 'Unexpected app archive: ' + name)
        checksum = (directory / (name + '.sha256')).read_text().strip().split()
        require(checksum == [digest, name], 'Unexpected checksum file: ' + name)
        with zipfile.ZipFile(archive) as package:
            require(package.testzip() is None, 'Corrupt app ZIP')
            info = plistlib.loads(package.read('Steam Mac Manager.app/Contents/Info.plist'))
        number = 2 if 'alpha.2-' in name else 3
        require(info['SUPublicEDKey'] == public_text, 'The app has a different public key')
        require(info['SMMReleaseVersion'] == f'0.2.0-alpha.{number}' and
                info['CFBundleVersion'] == str(200000 + number), 'Wrong app version')
        require(info['SURequireSignedFeed'] and info['SUVerifyUpdateBeforeExtraction'], 'Signing enforcement missing')

    raw = feed.read_bytes()
    require(hashlib.sha256(raw).hexdigest() == FEED_SHA256, 'The signed feed bytes changed')
    prefix = b'<!-- sparkle-signatures:\n'
    start = raw.rfind(prefix)
    require(start > 0, 'Missing feed signature')
    end = raw.find(b'-->', start + len(prefix))
    require(end > start and not raw[end + 3:].strip(), 'Unexpected content after the signature')
    fields = {}
    for line in raw[start + len(prefix):end].decode('utf-8').splitlines():
        if ':' in line:
            name, value = line.split(':', 1)
            require(name not in fields, 'Duplicate signing field')
            fields[name] = value.strip()
    content = raw[:start]
    require(int(fields['length']) == len(content), 'Wrong feed length')
    verify_signature(public, fields['edSignature'], content)
    items = ET.fromstring(content).findall('channel/item')
    require(len(items) == 1, 'Unexpected update items')
    item = items[0]
    require(item.findtext(NAMESPACE + 'version') == '200003' and
            item.findtext(NAMESPACE + 'shortVersionString') == '0.2.0-alpha.3' and
            item.findtext(NAMESPACE + 'channel') == 'preview', 'Wrong preview metadata')
    name = 'SteamMacManager-0.2.0-alpha.3-arm64.zip'
    data = (directory / name).read_bytes()
    enclosure = item.find('enclosure')
    require(enclosure.get('url') == 'https://github.com/Destorino5/steam-mac-manager/releases/download/v0.2.0-alpha.3/' + name,
            'Unexpected download URL')
    require(int(enclosure.get('length')) == len(data), 'Wrong download length')
    verify_signature(public, enclosure.get(NAMESPACE + 'edSignature'), data)
    print('PASS exact app archives, checksums, public keys, preview metadata and both Ed25519 signatures')


if __name__ == '__main__':
    verify(*map(Path, sys.argv[1:]))
