"""Build the Windows-profile save index from the reviewed Ludusavi manifest."""
from collections import defaultdict
import hashlib
from pathlib import Path
import posixpath
import sys
import yaml

revision = "d175aa02c064ec43f444bed427cc83c1e39e481f"
expected = "d7ebe31d1edfd215854a60eab24772efd265ed06f4516d27a7be1cf275eec450"
data = Path(sys.argv[1]).read_bytes()
if hashlib.sha256(data).hexdigest() != expected:
    sys.exit(f"Expected data/manifest.yaml from {revision}")
prefixes = {"<winAppData>": "AppData/Roaming", "<winLocalAppData>": "AppData/Local",
            "<winDocuments>": "Documents", "<home>": ""}
roots = ["AppData/Local/", "AppData/LocalLow/", "AppData/Roaming/", "Documents/", "Saved Games/"]
blocked = {"microsoft", "windows", "temp", "packages", "nvidia", "d3dscache", "crashdumps"}
index = defaultdict(set)
for game in yaml.load(data, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader)).values():
    ids = [game.get("steam", {}).get("id")] + game.get("id", {}).get("steamExtra", [])
    for spec, meta in game.get("files", {}).items():
        if "save" not in meta.get("tags", []):
            continue
        if not any(c.get("os", "windows") == "windows" and c.get("store", "steam") == "steam"
                   for c in (meta.get("when") or [{}])):
            continue
        head, sep, tail = spec.partition("/")
        if head not in prefixes or not sep:
            continue
        path = posixpath.normpath(posixpath.join(prefixes[head], tail.replace("<storeUserId>", "*")))
        root = next((r for r in roots if path.startswith(r)), None)
        if not root or any(c in path for c in "<>:\\\n\r\t") or "**" in path:
            continue
        parts = path[len(root):].split("/")
        if not parts or any(c in parts[0] for c in "*?[") or parts[0].lower() in blocked:
            continue
        if parts[0].lower() in {"my games", "games", "saved games"} and (len(parts) < 2 or any(c in parts[1] for c in "*?[")):
            continue
        for appid in ids:
            if type(appid) is int and appid > 0:
                index[appid].add(path)
out = Path(__file__).resolve().parents[1] / "Resources/adapter/save-locations"
out.mkdir(exist_ok=True)
for shard in range(16):
    rows = [f"{appid}\t{path}\n" for appid in sorted(index) if appid % 16 == shard for path in sorted(index[appid])]
    (out / f"{shard}.tsv").write_text("".join(rows), encoding="utf-8")
print(f"{len(index)} Steam app IDs, {sum(map(len, index.values()))} save locations")
