"""Run the registered SMM entry with two released Protium launchers and a recording Wine fixture."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

runner, older, newer = map(lambda arg: Path(arg).resolve(), sys.argv[1:])
root = Path(__file__).resolve().parents[1]


def put(path, value, executable=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(value)
    if executable:
        path.chmod(0o755)


def digest(path):
    return "sha256:" + hashlib.sha256(path.read_bytes()).hexdigest()


def publish(builds, version, scripts):
    folder = builds / version
    contents = folder / "Protium.app/Contents"
    published = contents / "Resources/steamplay"
    for name in ["steamplay", "steamplay-launch", "steamplay-run.sh", "steamplay-tools/proton-macos/run"]:
        dest = published / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(scripts / name, dest)
        dest.chmod(0o755)
    put(published / "VERSION", version)
    (contents / "Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier="com.redshot.protium",
        CFBundleShortVersionString=version, LSMinimumSystemVersion="0.0")))
    seal = contents / "_CodeSignature/CodeResources"
    put(seal, "fixture")
    put(contents / "SharedSupport/python/bin/python3", '#!/bin/sh\ncase "$2" in game|installscript|record|version) exit 0;; *) exit 88;; esac\n', True)
    put(contents / "SharedSupport/runtime/bin/wineserver", '#!/bin/sh\n[ "$1" = -w ]\n', True)
    put(contents / "SharedSupport/runtime/bin/wine", """#!/usr/bin/env python3
import os,sys,json
from pathlib import Path
pfx=Path(os.environ['WINEPREFIX'])
save=pfx/'drive_c/users/steamuser/AppData/Local/HoloCure/save_n.dat'
get=os.environ.get
event=dict(argv=sys.argv[1:], version=Path(__file__).parents[5].name, prefix=str(pfx),
           hud=get('MTL_HUD_ENABLED'), retina=get('WINE_MAC_RETINA'), fsync=get('WINEFSYNC'),
           settings=get('STEAMPLAY_HOME'), progress=save.read_text() if save.is_file() else None)
with open(get('TRACE'), 'a') as out: print(json.dumps(event),file=out)
if sys.argv[1:]==['wineboot','-u']:
    save.parent.mkdir(parents=True,exist_ok=True)
    (pfx/'system.reg').write_text('ready')
    sys.exit(0)
if get('WRITE_SAVE') is not None:
    save.parent.mkdir(parents=True,exist_ok=True)
    save.write_text(get('WRITE_SAVE'))
sys.exit(int(get('GAME_EXIT','37')))
""", True)
    clients = {}
    for name in ["steamclient.dll", "steamclient64.dll", "GameOverlayRenderer.dll", "GameOverlayRenderer64.dll"]:
        dll = folder / "steamclient-windows" / name
        put(dll, "fixture")
        clients[name] = digest(dll)
    put(folder / "receipt.json", json.dumps(dict(version=version, imageDigest=digest(seal), sealDigest=digest(seal), clientDigests=clients)))


with tempfile.TemporaryDirectory(prefix="smm protium ") as directory:
    work = Path(directory).resolve()
    support = work / "Application Support"
    smm = support / "Steam Mac Manager"
    builds = smm / "Protium/Builds"
    publish(builds, "0.7.0", newer)
    publish(builds, "0.6.2", older)
    tools = {}
    for pin in ["0.6.2", "0.7.0", "latest"]:
        name = "smm-proton-protium-" + pin
        folder = smm / "compatibilitytools.d" / name
        folder.mkdir(parents=True)
        for path in ["compatibilitytool.vdf", "toolmanifest.vdf"]:
            put(folder / path, "fixture")
        shutil.copy(runner, folder / "run")
        choice = dict(engine="protium", pin=None if pin == "latest" else pin, title="SMM Protium " + pin, preview=False)
        hashes = {f.name: digest(f) for f in folder.iterdir()}
        put(folder / "smm-choice.json", json.dumps(dict(choice=choice, hashes=hashes)))
        tools[pin] = folder / "run"

    steam = support / "Steam"
    lib = work / "External Steam Library"
    appid = "2420510"
    game = lib / "steamapps/common/Holo with spaces/Game.exe"
    base = lib / "steamapps/compatdata" / appid
    managed = base / "smm-protium"
    trace = work / "trace.jsonl"
    put(game, "game")
    put(steam / "Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib", "fixture")
    put(steam / "steamapps/libraryfolders.vdf", '"path" "' + str(lib) + '"\n')
    put(lib / ("steamapps/appmanifest_" + appid + ".acf"), '"installdir" "Holo with spaces"\n')
    fake = work / "bin"
    put(fake / "pgrep", '#!/bin/sh\n[ "$2" = steam_osx ]\n', True)
    if sys.platform != "darwin":
        put(fake / "stat", "#!/usr/bin/env python3\nimport os,sys\ns=os.stat(sys.argv[-1]);print({'%i':s.st_ino,'%z':s.st_size}[sys.argv[2]])\n", True)
    env = {"PATH": str(fake) + ":" + os.environ["PATH"], "HOME": str(work / "home"), "TRACE": str(trace),
           "SteamAppId": appid, "STEAM_COMPAT_APP_ID": appid, "STEAM_COMPAT_DATA_PATH": str(base)}
    protected = [steam / "config/config.vdf", base / "pfx/system.reg", base / "smm-hadron/pfx/system.reg",
                 base / "smm-bridgeplay/pfx/system.reg", base.parent / "111/pfx/keep"]
    for file in protected:
        put(file, file.name)
    cloud_save = base / "pfx/drive_c/users/crossover/AppData/Local/HoloCure/save_n.dat"
    put(cloud_save, "50 coins")
    args = ["--slot", "two words", "literal$arg"]

    def launch(pin, words, *, code=0, **overrides):
        proc = subprocess.run([str(tools[pin]), *words], env=dict(env, **overrides), text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        assert proc.returncode == code, (words, proc.returncode, proc.stdout, proc.stderr)
        return proc.stdout

    reported = launch("latest", ["getcompatpath"]).strip()
    # Foundation and pathlib spell macOS /var and /private/var aliases differently.
    assert Path(reported).is_absolute() and Path(reported).resolve() == managed.resolve(), (reported, str(managed))
    launch("latest", ["getnativepath"])
    assert not managed.exists() and not trace.exists()
    launch("latest", ["waitforexitandrun", str(game)], code=1, SteamAppId="111")
    assert not managed.exists()
    launch("latest", ["waitforexitandrun", str(game), "SMM_PROTIUM_HUD=1", *args, "SMM_HADRON_HUD=1", "SMM_BRIDGEPLAY_HUD=1"],
           code=0, WRITE_SAVE="51 coins", GAME_EXIT="0")
    first = [json.loads(s) for s in trace.read_text().splitlines()]
    assert [item["argv"] for item in first] == [["wineboot", "-u"], [r"c:\windows\system32\steam.exe", "Z:" + str(game).replace("/", "\\"), *args]], first
    assert (managed / "smm-protium-build").read_text().strip() == "0.7.0"
    assert first[-1]["progress"] == "50 coins" and first[-1]["hud"] == "1" and first[-1]["version"] == "0.7.0"
    assert all(Path(e["prefix"]).resolve() == (managed / "pfx").resolve()
               and Path(e["settings"]).resolve() == (managed / "steamplay").resolve() for e in first), first
    launch("0.6.2", ["run", str(game), "SMM_PROTIUM_RETINA=off", "SMM_PROTIUM_NOFSYNC=1", *args], code=37)
    e = json.loads(trace.read_text().splitlines()[-1])
    assert e["version"] == "0.6.2" and e["hud"] is None and e["retina"] == "0" and e["fsync"] == "0" and e["progress"] == "51 coins"
    launch("0.7.0", ["waitforexitandrun", str(game)], code=37)
    assert json.loads(trace.read_text().splitlines()[-1])["version"] == "0.7.0"
    shutil.move(builds / "0.7.0", work / "temporarily unavailable")
    launch("0.7.0", ["run", str(game)], code=1)
    launch("latest", ["run", str(game)], code=37)
    assert json.loads(trace.read_text().splitlines()[-1])["version"] == "0.6.2"
    assert all(f.read_text() == f.name for f in protected)
    assert not (work / "home/Library/Application Support/SteamPlay").exists()
    print("PASS registered Protium pins and Latest, both game verbs, status 37, private prefix, query, options and first HoloCure handover")
