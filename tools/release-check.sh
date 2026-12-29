#!/bin/bash
# Build and check a candidate from source. Never modify the index, publish a
# tag, or let the developer's packed compiler, refs or caches satisfy a gate.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d -t ycc-release.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
src=$work/source
mkdir "$src"
if [[ -n ${RELEASE_REF:-} ]]; then
    git archive --format=tar "$RELEASE_REF" | tar -xf - -C "$src"
else
    # Unlike an archive of HEAD, include edits, deletions and new sources.
    git ls-files -z --cached --others --exclude-standard |
        while IFS= read -r -d '' file; do
            if [[ -f $file || -L $file ]]; then printf '%s\0' "$file"; fi
        done | tar -cf - --null --no-recursion -T - | tar -xf - -C "$src"
fi
[[ ! -e $src/refs ]] || { echo 'release-check: refs/ must not be in the source archive' >&2; exit 1; }
python3 "$src/tools/bootstrap/update.py" --check

# All artifacts, including the compiler embedded in the browser script, must
# use the same patch version. Only the publishing job creates the tag.
base=$(<"$src/VERSION")
[[ $base =~ ^[0-9]+\.[0-9]+$ ]] || { echo 'VERSION must be MAJOR.MINOR' >&2; exit 1; }
patch=$(git tag -l "v$base.*" | awk -F. 'NF == 3 && $3 ~ /^[0-9]+$/ && $3 + 0 >= n { n = $3 + 1 } END { print n + 0 }')
tag=v$base.$patch
echo "release-check: building $tag from ${RELEASE_REF:-the working tree}"

# Some systems put a Bun compatibility shim before the real Node executable.
if [[ -z ${NODE:-} ]]; then
    while IFS= read -r candidate; do
        if [[ $("$candidate" --version) == v22.* ]]; then NODE=$candidate; break; fi
    done < <(type -aP node)
fi
if [[ -z ${NODE:-} || $("$NODE" --version) != v22.* ]]; then
    echo 'release-check: Node.js 22 is required (set NODE to its absolute path)' >&2
    exit 1
fi
PATH="$(dirname "$NODE"):$PATH"
export NODE PATH XDG_CACHE_HOME="$work/cache"
export CYCC="$src/cycc" YCC="$src/ycc" YREF="$src/ynew" YSELF="$src/ynew" YPORT_SELF=0 YQUIET=1
jobs=${YJOBS:-2}
(
    cd "$src"
    mkdir dist
    # One make invocation: ycc is phony, and the book and browser package
    # must use the same verified compiler. Check grammar before lsp-ext writes it.
    make -j1 BOOT=./cycc YTEST_BOOT=./ynew YCC_VERSION="$tag" JOBS="$jobs" \
        WEB_OUT=dist VSIX_OUT=dist/y-lang.vsix bootstrap-parity bootstrap-check \
        lsp-grammar-check ytest test-fast semantic-oracle ycc-aarch64 book-check book-web lsp-vsix
    ./ytest -j "$jobs" pkg
    [[ $(./ycc --version) == "ycc $tag" ]] || { echo 'release-check: wrong native compiler version' >&2; exit 1; }
    cp ycc ycc-aarch64 dist/
    ./ycc -D "YCC_VERSION=$tag" --target=win --gc=never -o dist/ycc.exe src/y/ycc.y
    ./ycc --std-pack "$work/windows.pack"
    cat "$work/windows.pack" >> dist/ycc.exe
    YCC="$src/dist/ycc" ./ytest lsp-e2e
    python3 -m zipfile -e dist/y-lang.vsix "$work/vsix"
    node src/tools/lsp/test/activation-check.js "$work/vsix/extension" dist/ycc
    (cd dist && sha256sum ycc ycc-aarch64 ycc.exe ycc.wasm ycc-web.js y-lang.vsix > SHA256SUMS)
    touch docs/build/site/.nojekyll
    if [[ ${RELEASE_FULL:-0} == 1 ]]; then
        mkdir refs
        make rebless-full YCC_VERSION="$tag" JOBS="$jobs" REBLESS_FULL_TIMEOUT="${REBLESS_FULL_TIMEOUT:-2400}"
        cmp refs/ycc.ref dist/ycc
    fi
)
if [[ -n ${RELEASE_OUT:-} ]]; then
    mkdir "$RELEASE_OUT"
    mv "$src/dist" "$RELEASE_OUT/dist"
    mv "$src/docs/build/site" "$RELEASE_OUT/site"
    printf '%s\n' "$tag" > "$RELEASE_OUT/tag"
fi
echo "release-check: $tag passed; nothing published"
