#!/usr/bin/env python3
"""Build the browser release assets.

usage: web-release.py YCC OUTDIR VERSION

OUTDIR/ycc.wasm    the compiler as a wasm module, with its std pack
OUTDIR/ycc-web.js  the same compiler, the embedding runtime (src/web/embed.js)
                   and the examples (examples/play/index.json), as one script

GitHub answers a release download without CORS headers, so a page cannot fetch
one. It can load a script from anywhere, which is why this asset is a script:
it hands everything to `yccRelease`, a function the page defines first.
"""
import base64
import gzip
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
WEB = ROOT / "src/web"
FORMAT = 1


def uleb(n):
    out = bytearray()
    while True:
        out.append(n & 127 | (128 if n > 127 else 0))
        n >>= 7
        if not n:
            return bytes(out)


def with_pack(module, pack):
    """The std pack as the module's last section: ycc finds it from the end of the file."""
    body = uleb(5) + b"ypack" + pack
    return module + b"\0" + uleb(len(body)) + body


IMPORT = re.compile(r"^import\s*\{([^}]*)\}\s*from\s*'\./([\w.]+)';\n", re.M)
EXPORT = re.compile(r"^export (?:async )?(?:const|let|function|class) (\w+)", re.M)


def link(entry, name):
    """The module `entry` and what it imports as one classic script defining `name`."""
    done, parts = [], []

    def visit(file, path):
        if file in path:
            sys.exit("web-release: import cycle: " + " -> ".join(path + [file]))
        if file in done:
            return
        text = (WEB / file).read_text()
        for _, dep in IMPORT.findall(text):
            visit(dep, path + [file])
        text = IMPORT.sub(lambda m: "const {%s} = M['%s'];\n" % (re.sub(r"\bas\b", ":", m[1]), m[2]), text)
        names = EXPORT.findall(text)
        text = re.sub(r"^export (?=(?:async )?(?:const|let|function|class) )", "", text, flags=re.M)
        left = re.search(r"^(?:import|export)\b.*", text, re.M)
        if left:
            sys.exit(f"web-release: {file}: cannot link '{left[0]}'")
        done.append(file)
        parts.append("M['%s'] = (() => {\n%s\nreturn { %s };\n})();\n" % (file, text, ", ".join(names)))

    visit(entry, [])
    return "var %s = (() => {\n'use strict';\nconst M = {};\n%sreturn M['%s'];\n})();\n" % (name, "".join(parts), entry)


def examples():
    out = []
    for ex in json.loads((ROOT / "examples/play/index.json").read_text()):
        files = {pathlib.PurePath(f).name: (ROOT / "examples" / f).read_text() for f in ex["files"]}
        out.append({**ex, "main": next(iter(files)), "files": files})
    return out


def main():
    ycc, out, version = sys.argv[1], pathlib.Path(sys.argv[2]), sys.argv[3]
    out.mkdir(parents=True, exist_ok=True)
    wasm, pack = out / "ycc.wasm", out / "std.pack.tmp"
    subprocess.run([ycc, "-D", f"YCC_VERSION={version}", "--target=web", "--emit=wasm",
                    "--gc=never", "-o", wasm, "src/y/ycc.y"], cwd=ROOT, check=True)
    subprocess.run([ycc, "--std-pack", pack], cwd=ROOT, check=True)
    module = with_pack(wasm.read_bytes(), pack.read_bytes())
    pack.unlink()
    wasm.write_bytes(module)
    files = {
        "ycc.wasm": module,
        "embed.js": link("embed.js", "Yweb").encode(),
        "examples.json": json.dumps(examples()).encode(),
    }
    protocol = int(re.search(r"PROTOCOL = (\d+)", (WEB / "embed.js").read_text())[1])
    head = {"format": FORMAT, "protocol": protocol, "version": version}
    packed = {n: base64.b64encode(gzip.compress(b, 9, mtime=0)).decode() for n, b in files.items()}
    script = "/* ycc %s for web pages: tools/web-release.py, src/web/embed.js */\n" % version
    script += "yccRelease(%s);\n" % json.dumps({**head, "files": packed}, separators=(",", ":"))
    (out / "ycc-web.js").write_text(script)
    print(f"ycc.wasm {len(module)} bytes, ycc-web.js {len(script)} bytes")


main()
