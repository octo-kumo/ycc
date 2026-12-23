#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
boot=$(mktemp -d -t ycc-boot.XXXXXX)/ycc
gh release download --pattern ycc --output "$boot" ||
  { echo "no previous release with a 'ycc' asset to bootstrap from" >&2; exit 1; }
chmod 755 "$boot"
echo "BOOT=$boot" >> "${GITHUB_ENV:-/dev/null}"
mkdir -p bootstrap
if ! make ynew BOOT="$boot" </dev/null; then
  # The release predates a language change these sources use: walk master
  # from the release's commit, each commit's compiler building the next.
  tag=$(gh release view --json tagName -q .tagName)
  git fetch --quiet --tags origin
  [ "$(git rev-parse --is-shallow-repository)" = false ] || git fetch --quiet --unshallow origin
  for c in $(git rev-list --reverse --first-parent "$tag..HEAD^"); do
    wt=$(mktemp -d -t ycc-stage.XXXXXX)
    git worktree add --quiet --detach "$wt" "$c"
    if make -C "$wt" ynew BOOT="$boot" </dev/null >/dev/null 2>&1; then
      cp "$wt/ynew" "$boot.next" && mv "$boot.next" "$boot"
      echo "bootstrap stage: $(git log --oneline -1 "$c")"
    fi
    git worktree remove --force "$wt"
  done
  # The output rename and newline grammar landed together. Older releases
  # need one intermediate parser before they can compile these sources.
  if ! "$boot" check test/y/native/t942_newline_separator.y </dev/null >/dev/null 2>&1; then
    tools/bootstrap-print.sh "$boot" "$boot.next"
    mv "$boot.next" "$boot"
  fi
  # Self-upgrade added Response.discard() in std/http.y together with
  # y_os_system_certs, y_host_os and y_os_exe_path in the compiler and runtime.
  # Older packed releases need one stage compiled from source with those three
  # host probes stubbed before they can build HEAD unmodified.
  probe=$(mktemp -t ycc-certs.XXXXXX.y)
  trap 'rm -f "$probe"' EXIT
  printf 'let b: [byte; 1] = [0; 1];\nlet _ = os_call("y_os_system_certs", &b[0], 0);\n' > "$probe"
  if ! "$boot" check "$probe" </dev/null >/dev/null 2>&1; then
    tools/bootstrap-host.sh "$boot" "$boot.next"
    mv "$boot.next" "$boot"
  fi
  rm -f "$probe"
  trap - EXIT
  make ynew BOOT="$boot" </dev/null
fi
make bootstrap-update BOOT="$boot" </dev/null
