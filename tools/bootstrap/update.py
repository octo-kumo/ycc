#!/usr/bin/env python3
"""Refresh the verified C seed, or check it without touching the checkout."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def source_manifest():
    src = ROOT / 'src/y'
    sources = [*src.glob('*.y'), *src.glob('lsp/*.y'),
               src / 'std/path.y', src / 'std/crypto.y', src / 'std/json.y']
    manifest = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in sorted(sources)}
    return (json.dumps(manifest, indent=2) + '\n').encode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true',
                        help='check the source manifest and, if supplied, regenerated C')
    parser.add_argument('generated', type=Path, nargs='?')
    args = parser.parse_args()
    if not args.check and not args.generated:
        parser.error('expected the verified generated C file')
    files = {'bootstrap/sources.json': source_manifest()}
    if args.generated:
        files['bootstrap/ycc.c'] = args.generated.read_bytes()
    for name, data in files.items():
        path = ROOT / name
        if path.is_file() and path.read_bytes() == data:
            continue
        if args.check:
            raise SystemExit(f'{name} is missing or stale; run make bootstrap-update and include both bootstrap files')
        path.write_bytes(data)


if __name__ == '__main__':
    main()
