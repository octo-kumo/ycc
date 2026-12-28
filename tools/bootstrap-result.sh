#!/bin/bash
# Build a temporary compiler that understands fail and Result<void, E>.
# The seed must see the previous std and its three compiler-side I/O clients.
# Leave this compiler unpacked: its first build needs the new std on disk.
set -euo pipefail
boot=$(realpath "${1:?usage: bootstrap-result.sh compiler output}")
out=$(realpath -m "${2:?usage: bootstrap-result.sh compiler output}")
cd "$(dirname "$0")/.."
if [[ "$out" == "$boot" || "$out" == "$PWD/refs/"* ]]; then
    echo "Choose a separate output outside refs/." >&2
    exit 1
fi
stage=$(mktemp -d -t ycc-result.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/src"
cp -R src/y src/web "$stage/src/"
git archive 2374fdada2ab76c7271b00d231a8765afa3cddf2 \
    src/y/std src/y/pkg.y src/y/upgrade.y src/y/ycc.y | tar -x -C "$stage"
cd "$stage"
"$boot" --gc=never -o compiler src/y/ycc.y
install -m 755 compiler "$out"
