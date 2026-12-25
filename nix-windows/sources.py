"""The source of everything in a Windows build of Nix, as its licences ask.

usage: sources.py <derivations.json> <runtime paths> <shipped files> <out dir>

<derivations.json> is `nix derivation show -r` of the build, <runtime paths> a
file of `nix path-info -r` of its result, <shipped files> the store paths of the
files that are published, each of which has to be accounted for. What ends up on
Windows is what was cross-compiled and is in both; for each, the sources and patches its derivation
names are realised and copied to <out dir>/<package>/.
"""

import json
import os
import re
import shutil
import subprocess
import sys

STORE = "/nix/store/"


def full(path):
    return path if path.startswith("/") else STORE + path


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for v in value.values():
            yield from strings(v)
    elif isinstance(value, list):
        for v in value:
            yield from strings(v)


def main(shown, runtime, shipped, out):
    with open(shown) as f:
        derivations = json.load(f)
    derivations = derivations.get("derivations", derivations)
    with open(runtime) as f:
        runtime = {line.strip() for line in f if line.strip()}

    with open(shipped) as f:
        shipped = {"/".join(line.split("/")[:4]): line.strip() for line in f if line.strip()}
    runtime |= set(shipped)

    made_by = {}
    for name, d in derivations.items():
        for o in d["outputs"].values():
            if o.get("path"):
                made_by[full(o["path"])] = full(name)

    packages = {}
    for d in derivations.values():
        outputs = {full(o["path"]) for o in d["outputs"].values() if o.get("path")}
        if "w64-mingw32" in d["name"] and outputs & runtime:
            packages[d["name"]] = d
            shipped = {root: file for root, file in shipped.items() if root not in outputs}
    assert not shipped, f"no package for {sorted(shipped.values())}"

    for name, d in sorted(packages.items()):
        env = dict(d.get("env", {}))
        if "__json" in env:
            env.update(json.loads(env["__json"]))
        env.update(d.get("structuredAttrs") or {})
        wanted = []
        for key in ("src", "srcs", "patches"):
            for text in strings(env.get(key, "")):
                wanted += re.findall(r"/nix/store/[0-9a-z]{32}-[^\s/]+(?:/\S+)?", text)
        target = os.path.join(out, name)
        os.makedirs(target, exist_ok=True)
        for i, path in enumerate(dict.fromkeys(wanted)):
            root = "/".join(path.split("/")[:4])
            if not os.path.exists(root):
                subprocess.run(["nix-store", "--realise", made_by.get(root, root)], check=True, stdout=subprocess.DEVNULL)
            to = os.path.join(target, f"{i:02}-{os.path.basename(path)[33:] if path == root else os.path.basename(path)}")
            if os.path.isdir(path):
                shutil.copytree(path, to, symlinks=True)
            else:
                shutil.copyfile(path, to)
        print(name, len(wanted))
        assert wanted or "wrapper" in name, f"{name} names no source"


main(*sys.argv[1:])
