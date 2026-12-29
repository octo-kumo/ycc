#!/bin/bash
# Exercise the Handbook against the compiler that supplied its public API.
set -euo pipefail
cd "$(dirname "$0")/.."
previews=
if (( $# )); then
    if [[ $# != 2 || $1 != --previews || -z ${2:-} ]]; then
        echo "usage: $0 [--previews DIR]" >&2
        exit 2
    fi
    previews=$2
fi

tmp=$(mktemp -d -t y-book-check.XXXXXXXX)
tmp=$(cd "$tmp" && pwd)
trap 'rm -rf "$tmp"' EXIT
./ycc run src/tools/bookgen.y -- --extract-examples "$tmp/ex" </dev/null
sources=("$tmp/ex")
if [[ -n $previews ]]; then
    sources=("$tmp/ex/ui" "$tmp/ex/image")
    mkdir -p "$previews" "${sources[@]}"
fi

run_example() {
    local file=$1 input="${1%.y}.input" expected="${1%.y}.expected"
    local work="${2:-${1%-ex-*}.work}"
    mkdir -p "$work" || return 1
    ./ycc "$file" -o "$file.bin" || return 1
    if [[ ! -f $input ]]; then input=/dev/null; fi
    if ! (cd "$work" && timeout 20s "$file.bin" <"$input" >"$tmp/out" 2>"$tmp/err"); then
        cat "$tmp/out" "$tmp/err"
        return 1
    fi
    if [[ -f $expected ]]; then diff -u "$expected" "$tmp/out"; fi
}

check_diagnostic() {
    local file=$1 wanted=$2 status=0
    ./ycc check "$file" 2>"$tmp/err" || status=$?
    diff -u "${file%.y}.expected" "$tmp/err" || return 1
    [[ $status == "$wanted" ]]
}

check_example() {
    case "$1" in
        */ex/error/*)   check_diagnostic "$1" 1 ;;
        */ex/warning/*) check_diagnostic "$1" 0 ;;
        */ex/check/*)   ./ycc "$1" -o "$tmp/app" ;;
        */ex/kernel/*)  ./ycc --target=kernel "$1" -o "$tmp/boot.elf" ;;
        */ex/web/*)     ./ycc --target=web --emit=wasm "$1" -o "$tmp/app.wasm" ;;
        */ex/ui/*|*/ex/image/*)
            # One private directory per illustration: the previous program's
            # PNG must not make a later example that forgot to save pass.
            local png="$1.work/figure.png"
            UI_SHOT="$png" run_example "$1" "$1.work" && test -s "$png" || return 1
            if [[ -n $previews ]]; then
                cp "$png" "$previews/$(basename "$1" .y).png"
            fi
            ;;
        */ex/native/*|*/ex/project/*) run_example "$1" ;;
        *)              run_example "$1" && ./ycc --target=web --emit=wasm "$1" -o "$tmp/app.wasm" ;;
    esac
}

# Local steps in one lesson (e.g. create, then read a file) share a fresh
# directory. Keep them in chapter order even when there are over nine steps.
find "${sources[@]}" -type f -name '*.y' -print0 | sort -zV >"$tmp/list"
count=0
failed=0
while IFS= read -r -d '' file; do
    count=$((count + 1))
    if ! check_example "$file" </dev/null; then
        echo "FAIL: ${file#"$tmp/ex/"}" >&2
        failed=$((failed + 1))
    fi
done <"$tmp/list"
echo "book-check: checked $count examples ($failed failures)"
if (( !count || failed )); then exit 1; fi

# The files in the project reader include libraries and interactive programs.
# Check each file with its imports, without launching applications.
if [[ -z $previews && -f $tmp/ex/projects.txt ]]; then
    projects=0
    while IFS= read -r file; do
        source_file=$file
        if [[ $file == examples/badapple/badapple.y && ! -e examples/badapple/t80 ]]; then
            # The optional embedded data isn't in Git. Type-check the exact
            # source with an empty file, without writing into the checkout.
            echo "book-check: $file uses a temporary empty t80 (type check only)"
            source_file=$tmp/badapple.y
            cp "$file" "$source_file"
            : >"$tmp/t80"
        fi
        ./ycc check "$source_file" </dev/null || { echo "FAIL: $file" >&2; exit 1; }
        projects=$((projects + 1))
    done <"$tmp/ex/projects.txt"
    echo "book-check: checked $projects project sources"
fi
