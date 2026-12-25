# The Y Handbook (`docs/book/`)

This directory holds the beginner-friendly **Y Handbook**, written in Markdown.
It sits alongside the formal **Language Reference Manual** in `docs/src/*.tex`.

Both are compiled into a single static web site (`docs/build/site/`) by
`src/tools/bookgen.y` (written in Y), and `docs/book/*.md` also emits a
Tectonic-ready LaTeX source (`docs/build/handbook.tex`) so you never maintain
two copies of the Handbook.

## Structure

- `PLAN.md` — Editorial blueprint, sectionization, and voice guidelines.
- `SUMMARY.md` — Ordered Table of Contents (Parts I–IV) read by `bookgen.y`.
- `01-*.md` .. `12-*.md` — Handbook chapters with runnable ` ```y,runnable ` snippets.
- `../src/*.tex` — Formal Reference Manual (automatically parsed as Part V).
- `../web/` — Static HTML/CSS/JS shell and `ycc-web.js` browser sandbox runtime.

## Local commands

```sh
# Build the unified Handbook + Reference web site (docs/build/site/)
make book

# Extract every ```y,runnable snippet and run it through ./ycc
make book-check

# Build the Handbook PDF from docs/build/handbook.tex (needs tectonic)
make book-pdf
```

## Testing with a local `ycc-web.js`

By default, the web site fetches the latest `ycc-web.js` release asset from
`octo-kumo/ycc` on GitHub and caches it in IndexedDB. To test an unreleased
local web build, run `make web-release`, serve the repo root over HTTP, and open:

```text
http://localhost:8000/docs/build/site/?engine=/_check/web-release/ycc-web.js
```
