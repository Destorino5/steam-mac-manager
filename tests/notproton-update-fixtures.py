"""Generate synthetic future packages from the real release's consumed resources."""
import copy
import pathlib
import sys
import zipfile

source, directory = map(pathlib.Path, sys.argv[1:3])
bundle = "NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle/"
payload = "Contents/Resources/payload/"
paths = [line.split("\t")[1] for line in pathlib.Path("Resources/adapter/crossover-components.tsv").read_text().splitlines()]
with zipfile.ZipFile(source) as released:
    for stem in ["compatible", "bridge-change", "launcher-change"]:
        with zipfile.ZipFile(directory / (stem + ".zip"), "w", zipfile.ZIP_DEFLATED) as output:
            for path in paths:
                info = released.getinfo(bundle + path)
                data = released.read(info)
                if path == payload + "run":
                    data += b"\n# fixture: new upstream game launcher\n"
                    if stem == "launcher-change":
                        data = data.replace(b'getcompatpath)', b'changed-verb)')
                if path == payload + "bridge/steam.exe" and stem == "bridge-change":
                    data += b"changed native bridge"
                if path == payload + "fonts/liberation-fonts/LICENSE":
                    data += b"\nfixture: updated auxiliary file\n"
                output.writestr(copy.copy(info), data)
