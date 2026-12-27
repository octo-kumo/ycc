# Writing and checking the Handbook

## Teaching sequence

[SUMMARY.md](SUMMARY.md) is the only list of chapters. It determines order, grouping and titles for the reader and PDF.

1. Start with a complete program. Teach a binding, a calculation, a string and control flow in separate steps. Work the ticket problem without requiring functions or collections.
2. Introduce each data structure before combining it with callbacks or generics. Use the reading list to check which objects are shared.
3. Distinguish absence, alternatives, patterns and failure. Validate one score before combining the reader and parser.
4. Follow an actual project from imports to a build. Explain where memory, resource ownership, concurrency and targets affect choices.
5. Give each public standard module a guide. Start with representative operations, not a list of signatures. Move large topics such as UI layout into follow-up lessons. Close with tested projects.
6. Follow the same program through the compiler before branching out to a specific pass. Include commands readers can repeat, what to inspect and which details depend on the current implementation.

Keep formal syntax and evaluation rules in `docs/src/`. When a lesson exposes a conflict with the reference, check the behavior on the current compiler and update both descriptions.

## A lesson

- Put an exact matching `# Title` in each file and `- [Title](file.md)` under a `## Group` in the contents. File stems are public chapter IDs. Use unique section headings, a verb and a concrete task.
- Explain the input, the new idea and the predicted effect. Use the smallest complete program that shows the difference. Explain an important boundary or a likely mistake. Suggest one change and tell the reader how to check it.
- Teach independent steps before combining them. Keep examples deterministic and local when possible. Separate a result from an optional value, and a borrow from ownership. Describe cleanup on failure as well as success.
- The renderer supports paragraphs, inline code, bold, links, lists, simple tables, callouts, two levels of subheadings and fenced blocks. Use relative links to `other-chapter.md`. Link each repository Y example from `example-projects.md` with a relative path starting `../../examples/`. Use `../compiler/examples/` in `compiler-lab.md` for the small pass demonstrations. The generator embeds the linked `.y` sources for offline reading. The PDF uses repository links. Keep long shell commands short enough for the PDF.
- Prefer the surrounding heading as the example name. If necessary, put `title="A specific task"` after the fence mode. Each tagged program gets its own file and an entry in the Examples view.

## Choose a fence mode

| Fence | What `make book-check` does |
|---|---|
| `y,runnable` | Run natively and compile to WebAssembly. Show an editor and Run button. Do not depend on other programs, input files, interactive stdin or the network. |
| `y,native` | Build and run locally in a temporary scratch directory. Explain required files and side effects. |
| `y,ui` | Build and run a desktop frame loop with `UI_SHOT`. Require a nonempty screenshot. Set a small `ui.window` size. Use `y,native` for finite headless event tests. |
| `y,image` | Run in a private directory. Save a small PNG as `figure.png`. Tell the reader to use an empty directory and explain any overwrite. |
| `y,check` | Build a native executable without starting it. Use for live services, real devices and interactive terminals. |
| `y,web` | Build WebAssembly without assuming a page, browser permission or external resource. |
| `y,kernel` | Build a freestanding kernel image. This does not boot a guest. |
| `y,error` / `y,warning` | Run `ycc check`. Require rejection or success respectively, with exactly the following `diagnostic` block on standard error. |
| `y,project file="rates.y"` | Supply a unique filename. Compile and run with other project listings in the same lesson available as sibling files. |
| `y` | Display a fragment only. Tag every complete program with a checked mode. |

Describe each illustration on the opening fence, for example `y,ui alt="A green Save button at the end of the row."` or `y,image alt="Two blue circles with equal radii."`. The web and PDF builds use `make book-previews` and `--previews _check/book-previews` to embed the actual PNGs produced by the current programs, not checked-in image files.

Native examples in one lesson run in chapter order in a fresh directory for that lesson. If later steps read a file created earlier, name the prerequisite explicitly. Do not share files between chapters.

An `input` block after a native example supplies standard input. An `output` block after a portable, native or project example checks standard output verbatim, including the final line feed. Prose can explain the result between blocks. Do not assert platform-specific paths, timings or scheduling order. Use `console` for a shell transcript, not an output assertion.

## Generated API and publication

`src/tools/book_api.y` reads the public export list and lexes declarations in `src/y/std/NAME.y` or `src/y/std/NAME/NAME.y`, plus `NAME.generic.y` when present. A new module needs `std-NAME.md`, a contents entry, a directory link and at least one checked example importing `std.NAME;`. Do not maintain a second list of signatures. Add useful hover documentation next to its declaration.

`src/tools/bookgen.y` writes both the Handbook's TeX and the unified site. `docs/web/` holds the reader, search, examples and sandbox. The formal reference is read in the order specified by `docs/src/index.tex`. The release workflow for the book is `.github/workflows/pages.yml`.

Before publishing:

1. Run `make book-check` and inspect any failed example by chapter and number. After a generator build, `./_check/bookgen --extract-examples DIR` writes sources and expected files to an empty directory, plus `projects.txt` listing the linked repository examples. The check also runs `ycc check` on each linked source. If the local `badapple/t80` data is absent, it checks a temporary copy with an empty embed file; it never runs that program.
2. Run `make book-pdf` and inspect long lines, code punctuation, cross-references and page breaks. Use `make docs` for the reference.
3. Run `make book-web`. Exercise changed portable examples with **Run**, check a qualified API search and verify direct links at both wide and narrow widths. A WebAssembly compile alone is not a browser execution test.
4. For project, service or hardware examples, check the documented steps in an appropriate environment. State any limitations rather than implying that a compile-only example ran.
