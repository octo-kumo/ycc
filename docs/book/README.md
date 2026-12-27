# The Y Handbook

[Start with one line of Y](01-getting-started.md) · [Contents](SUMMARY.md) · [Standard library](12-targets-and-stdlib.md) · [Example projects](example-projects.md) · [Inside the compiler](compiler-front-end.md)

The Handbook teaches by changing one thing at a time. Work through the chapters in order or use the library directory as a guide to a particular task. The short programs are complete unless the text explicitly describes a file in a multi-file project. The practice chapters ask you to make a prediction before showing the answer.

The web edition includes the [formal language reference](../src/index.tex). The web and PDF editions add the public declarations, overloads, constructors, methods and available hover comments to each library guide, using the library in this checkout.

## Read locally

Run these commands from the checkout root. They use the current compiler, not the blessed comparison executable.

```sh
make book-check
make book-web
```

Open `docs/build/handbook.html` directly. It includes the book, the reference and the browser compiler. You can edit and run the portable programs offline. To serve a site instead, run `python3 -m http.server --bind 127.0.0.1 --directory docs/build/site 8000` and open `http://127.0.0.1:8000/`.

- Search the lessons, code and API by a phrase, a compiler option or a name like `std.json`, `fs.read_text` or `std.fs.File.seek`. Copy a section's URL to return to it later. Browser Back and Forward work across chapters and sections.
- **Examples** filters programs by their title, chapter, source or how to run them. Select **Run in browser** to restrict the list to portable programs. **Read chapter** opens the corresponding listing in context. Only portable programs offer **Open in Sandbox**.
- **Examples → Project sources** searches the full Y sources linked from the project guide and the [compiler lab](compiler-lab.md). Follow a source link to read a file offline, switch files with the selector and close to return to the lesson. Only source is embedded, not project assets.
- **Run** uses the editor's current text. **Reset** restores the listing. Changes are temporary. Save work you want to keep before leaving a chapter.
- Local programs may need a terminal, files, a desktop or a particular device. Check the surrounding instructions. Use a fresh scratch directory for file-writing programs.

## Build options

| Command | Output or check |
|---|---|
| `make book` | Lightweight `docs/build/site/` and `docs/build/handbook.tex` without generated illustrations. Run loads the latest release when needed, with an IndexedDB cache. |
| `make book-web` | Site plus `docs/build/handbook.html` with illustrated drawing and window examples plus this checkout's matching compiler. Uses `make web-release` (Python 3 and Node 22). This is the build used for Pages. |
| `make book-check` | Check the contents and public library coverage. Compile the examples in their declared modes, run local, multi-file and portable programs and compare supplied outputs. Type-check the linked project sources. |
| `make book-pdf` | `docs/build/handbook.pdf`, with lessons, diagrams, window screenshots and API listings. Requires Tectonic. Does not replace a previously built site. |
| `make docs` | `docs/build/manual.pdf`, the formal reference. Requires Tectonic. |

The web and PDF builds run the desktop window listings headlessly and the drawing programs in private scratch directories to generate their illustrations. Use `make book` to read without running example programs. For all outputs, run `make book-check book-pdf docs book-web`. The last site build selects its default browser compiler. For a local test the `?engine=` query string overrides that choice with a same-origin or localhost `ycc-web.js`. For example, after `make web-release`, serve the checkout root on loopback and open `/docs/build/site/?engine=/_check/web-release/ycc-web.js`.

The source of truth for chapter order is [SUMMARY.md](SUMMARY.md). Read the [writing and verification guide](PLAN.md) before adding a lesson. Do not edit or commit `docs/build/`.
