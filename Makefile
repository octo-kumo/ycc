# y compiler. AGENTS.md has the workflow; `make help` lists the targets.
#
# cycc is the generated C seed (bootstrap/ycc.c); ycc is built from current
# Y sources by that seed, carries its std pack and must reproduce itself.

GCC     = gcc
YCC_VERSION ?= v$(strip $(shell cat VERSION)).0-dev
YCC_VER_FLAG = -D YCC_VERSION=$(YCC_VERSION)

YCC_SRCS = $(wildcard src/y/*.y src/y/lsp/*.y) src/y/std/fs.y src/y/std/net.y src/y/std/struct.y \
           src/y/rt/prelude.y src/y/std/process.y src/y/rt/rt.y src/y/rt/str.y src/y/kernel/kernel.y
# Nothing is embedded in the compiler: std units and the runtime assembly are
# compiled into the pack attached to ycc, so an edit to any of them rebuilds
# every packed binary. cycc and a bootstrap generation read them from disk.
STD_SRCS  = $(wildcard src/y/std/*.y src/y/rt/*.y src/y/kernel/*.y) src/y/std/tui.unicode \
            $(wildcard src/y/std/ui/*.* src/y/std/ui/assets/* src/y/std/gpu/*.*) \
            $(wildcard src/y/std/window/*.y src/y/std/gfx/*.y src/y/std/scene/*.* src/y/std/viewport/*.y) \
            $(wildcard src/y/std/assets/*.y) \
            src/c/ui_macos.m src/c/ui_macos_arm64.s src/c/ui_macos.mk
ARCH_SRCS = $(wildcard src/y/arch/*.s)
# The JavaScript host: the pack carries each file (web_asset_names), so an edit
# under src/web rebuilds every packed binary.
WEB_SRCS  = $(wildcard src/web/*.js src/web/*.json src/web/*.html src/web/*.css)
OS_SRCS   = $(wildcard os/kernel/*.y os/uland/*.y os/tools/*.y os/assets/font8x16.bin os/assets/wallpaper.yvg)

JOBS ?= $(shell nproc)
# Bound the whole development bless, including recursive make prerequisites.
REBLESS_TIMEOUT ?= 60
REBLESS_FULL_TIMEOUT ?= 120
# BASE and NEW are the two compilers `check`, `corpus-diff` and the benchmarks compare.
# The comparison reference can predate language changes in src/y.
BOOT ?= ./cycc
BASE ?= refs/ycc.ref
NEW  ?= ./ynew
NEW_DEP = $(if $(filter ./ynew ynew,$(NEW)),ynew)

# $(call PACKSTUB,BIN,OUT): OUT = BIN with the pack stub AND the std pack,
# framed as base || STUB || LEN8 || "YCCSTUB1" || stdpack || LEN8 || "YCCPACK1".
# STUB bundles x86-64 and AArch64 executables as YCCSTB2! || LEN8 || x86 || arm.
# Each stub is src/y/packstub.y compiled by BIN itself; the std pack keeps the
# last 16 bytes so self_pack and --std-pack are untouched. Only a compiler that
# can --pack carries one (ycc, ynew, the rebless artifact).
PACKSTUB = ./$(1) --target=linux --gc=never -o $(2).xstub src/y/packstub.y && ./$(1) --target=linux --arch=aarch64 --gc=never -o $(2).astub src/y/packstub.y && printf 'YCCSTB2!%08d' $$(stat -c%s $(2).xstub) > $(2).stub && cat $(2).xstub $(2).astub >> $(2).stub && ./$(1) --std-pack $(2).pack && n=$$(stat -c%s $(2).stub) && printf '%08dYCCSTUB1' $$n > $(2).stub.len && cat $(if $(3),$(3),$(1)) $(2).stub $(2).stub.len $(2).pack > $(2).next && chmod 755 $(2).next && mv -f $(2).next $(2) && rm -f $(2).pack $(2).stub $(2).stub.len $(2).xstub $(2).astub

all: cycc

help:
	@sed -n 's/^## //p' $(MAKEFILE_LIST)

## ── build ────────────────────────────────────────────────────────────────
# The generated seed links only the value and host runtime.
BOOT_RUNTIME = src/c/yv.c src/c/host.c
BOOT_HEADERS = src/c/yv.h src/c/host.h src/c/ylong.h tools/bootstrap/runtime.h tools/bootstrap/gc.h
BOOT_FLAGS = -std=gnu99 -O1 -g -DYV_GC -include tools/bootstrap/gc.h -Itools/bootstrap -Isrc/c
BOOT_LIBS = -l:libgc.so.1 -lm

## cycc        GCC builds the generated C seed (requires libgc.so.1)
cycc: bootstrap/ycc.c $(BOOT_RUNTIME) $(BOOT_HEADERS)
	$(GCC) $(BOOT_FLAGS) bootstrap/ycc.c $(BOOT_RUNTIME) $(BOOT_LIBS) -o cycc
	@echo "cycc built from generated C ($$(stat -c%s cycc) bytes)"

## release-check verify the pending tree and build every release asset without publishing
## bootstrap-check verify the source manifest and regenerated C without updating either
## clean-bootstrap-check build all generations from the committed archive offline
.PHONY: release-check bootstrap-check bootstrap-parity clean-bootstrap-check
release-check:
	@tools/release-check.sh </dev/null

bootstrap-parity: ycc ynew
	cmp ycc ynew

ARCHIVE_REF ?= HEAD
clean-bootstrap-check:
	@set -eu; d=$$(mktemp -d -t ycc-clean.XXXXXXXX); trap 'rm -rf "$$d"' EXIT; \
	  git archive --format=tar "$(ARCHIVE_REF)" > "$$d/source.tar"; \
	  tar -xf "$$d/source.tar" -C "$$d"; \
	  test ! -e "$$d/refs"; \
	  $(MAKE) -C "$$d" BOOT=./cycc bootstrap-parity </dev/null

## c-bootstrap build the hosted compiler from freshly generated C without GC
## c-bootstrap-test compare the C backend's supported constructs with native Y
## c-bootstrap-smoke also build and run Hello World through the generated compiler
## c-bootstrap-gc build the generated compiler with the installed libgc.so.1 collector
## bootstrap-update refresh the checked-in C seed and its Y source manifest
# Run the backend with the current self-hosted compiler, not the comparison
# reference. The seed itself still builds with GCC alone.
CGEN_SRCS = $(filter-out tools/bootstrap/test.y tools/bootstrap/update.y,$(wildcard tools/bootstrap/*.y))
_check/bootstrap.c: ynew $(CGEN_SRCS)
	mkdir -p _check
	./ynew run tools/bootstrap/generate.y -- src/y/ycc.y -o $@ </dev/null

c-bootstrap: _check/bootstrap.c
	$(GCC) -std=gnu99 -O1 -g -Itools/bootstrap -Isrc/c _check/bootstrap.c $(BOOT_RUNTIME) -lm -o _check/cycc-generated

c-bootstrap-gc: _check/bootstrap.c
	$(GCC) $(BOOT_FLAGS) $< $(BOOT_RUNTIME) $(BOOT_LIBS) -o _check/cycc-generated-gc

bootstrap-check: _check/bootstrap.c
	./ynew run tools/bootstrap/update.y -- --check $<

bootstrap-update: c-bootstrap-gc
	_check/cycc-generated-gc --gc=never -o _check/seed-y1 src/y/ycc.y
	_check/seed-y1 --std-pack _check/seed-std.pack
	cat _check/seed-y1 _check/seed-std.pack > _check/seed-y1p
	chmod 755 _check/seed-y1p
	_check/seed-y1p --gc=never -o _check/seed-y2 src/y/ycc.y
	cat _check/seed-y2 _check/seed-std.pack > _check/seed-y2p
	chmod 755 _check/seed-y2p
	_check/seed-y2p --gc=never -o _check/seed-y3 src/y/ycc.y
	cmp _check/seed-y2 _check/seed-y3
	./ynew --gc=never -o _check/seed-independent src/y/ycc.y
	cmp _check/seed-y1 _check/seed-independent
	./ynew run tools/bootstrap/update.y -- _check/bootstrap.c
	cp _check/cycc-generated-gc cycc

c-bootstrap-test: ynew
	./ynew run tools/bootstrap/test.y </dev/null

c-bootstrap-smoke: c-bootstrap
	./ynew run tools/bootstrap/test.y -- --bootstrap _check/cycc-generated </dev/null

## ycc         the generated C seed builds Y; attach the pack and verify a self-compile
# Build the root project, then verify it against an independent standalone
# compile. Neither side may reuse an image from a previous build.
ycc: cycc y.toml $(YCC_SRCS) $(STD_SRCS) $(ARCH_SRCS) $(WEB_SRCS)
	./cycc build --no-cache $(YCC_VER_FLAG)
	$(call PACKSTUB,build/ycc,ycc)
	./ycc $(YCC_VER_FLAG) --no-cache --gc=never -o _ycc src/y/ycc.y
	cmp build/ycc _ycc
	rm -f _ycc
	@echo "verified: generated C seed output == Y self-compile (byte-identical)"

# A fresh checkout has no blessed reference: seed it from the verified ./ycc.
# `make rebless` replaces it later; once it exists it is never rebuilt here.
ifeq ($(wildcard refs/ycc.ref),)
refs/ycc.ref: ycc
	mkdir -p refs
	cp ycc refs/ycc.ref
	cd refs && sha256sum *.ref > SHA256SUMS
endif

## ynew        src/y built by BOOT, then twice by itself (generations 2 and 3
##             must be identical); override BOOT to use another current compiler
ynew: $(YCC_SRCS) $(BOOT) $(STD_SRCS) $(ARCH_SRCS) $(WEB_SRCS)
	$(BOOT) $(YCC_VER_FLAG) --gc=never -o _ynew1 src/y/ycc.y
	./_ynew1 $(YCC_VER_FLAG) --gc=never -o _ynew2 src/y/ycc.y
	$(call PACKSTUB,_ynew2,_ynewp)
	./_ynewp $(YCC_VER_FLAG) --gc=never -o _ynew3 src/y/ycc.y
	cmp _ynew2 _ynew3
	mv _ynewp ynew
	rm -f _ynew1 _ynew2 _ynew3
	@echo "ynew built from src/y by $(BOOT): generations 2 and 3 are byte-identical"

## ycc-aarch64 build a self-contained AArch64 Linux compiler with both pack stubs
ycc-aarch64: ynew $(YCC_SRCS) $(STD_SRCS) $(ARCH_SRCS) $(WEB_SRCS)
	@d=$$(mktemp -d -t y-aarch64.XXXXXXXX) || exit $$?; trap 'rm -rf "$$d"' EXIT; \
	  ./ynew $(YCC_VER_FLAG) --target=linux --arch=aarch64 --gc=never -o "$$d/base" src/y/ycc.y </dev/null && \
	  $(call PACKSTUB,ynew,"$$d/packed","$$d/base") && \
	  cp "$$d/packed" $@

## ytest       the test runner and the development tools, written in Y
##             (src/tools/ytest; `./ytest help`); use YTEST_BOOT=./cycc for a seed-only build
YTEST_SRCS = $(wildcard src/tools/ytest/*.y)
YTEST_BOOT ?= ./ynew
ytest: $(YTEST_BOOT) $(YTEST_SRCS) $(STD_SRCS) $(ARCH_SRCS)
	$(YTEST_BOOT) --gc=auto -o _ytest.next src/tools/ytest/ytest.y </dev/null
	mv _ytest.next $@

## aarch64-test cross-compile the native fixtures and run them with qemu-aarch64
aarch64-test: cycc ynew ytest
	CYCC=$(CURDIR)/cycc YREF=$(CURDIR)/ynew YCC=$(CURDIR)/ynew ./ytest -j4 aarch64

## pack-bench  what --pack costs: the packed size of ./ycc method by method,
##             with the external compressors' floor and the startup overhead
pack-bench: ycc ytest
	./ytest pack-bench ./ycc

## cycc.exe    the generated C seed cross-built for Windows (no collector)
ifeq ($(OS),Windows_NT)
MINGW ?= $(GCC)
else
MINGW ?= x86_64-w64-mingw32-gcc
endif
cycc.exe: bootstrap/ycc.c $(BOOT_RUNTIME) $(BOOT_HEADERS)
	$(MINGW) -std=gnu99 -O1 -g -Wl,--stack,16777216 -Itools/bootstrap -Isrc/c bootstrap/ycc.c $(BOOT_RUNTIME) -lm -o cycc.exe

## pe-test     the Windows gates: PEs run on a real Windows machine named in the
##             git-ignored .pe-vm.conf (pe-vm.conf.example; ssh to a VM, or the
##             local backend on Windows). Never wine; not part of `make test`.
##             The compiler under test is $(NEW).
pe-test: ytest $(NEW_DEP)
	./ytest pe-gate $(NEW)
	./ytest pe-packinv $(NEW)
	./ytest pe-fixtures $(NEW)

## pe-cycc     cycc.exe run on that machine compiles what cycc compiles
pe-cycc: ytest cycc cycc.exe
	./ytest cycc-win

## os          Y-OS image and filesystem in os/build/; run-os boots it
os/build/os.img os/build/os.fs: ycc ytest $(OS_SRCS) $(STD_SRCS)
	./ytest os-build ./ycc
os: os/build/os.img
run-os: os
	./ytest os-run

## run-os-gui  boot Y-OS with a screen (OS_VGA=virtio|std, OS_AUDIO=pipewire|pa|none);
##             F1 or F12 flips terminal and GUI
run-os-gui: os
	./ytest os-run --gui

## ── the development loop ─────────────────────────────────────────────────
## dev         run selected suites with the current native compiler (SUITES="native ycc")
## fixture     run native fixtures by name substring, e.g. make fixture MATCH=json
.PHONY: dev fixture
dev: ynew ytest
	CYCC=$(CURDIR)/ynew YREF=$(CURDIR)/ynew YCC=$(CURDIR)/ynew YSELF=$(CURDIR)/ynew YPORT_SELF=0 ./ytest -j $(JOBS) $(or $(SUITES),native ycc) </dev/null

fixture:
	@test -n "$(MATCH)" || { echo "usage: make fixture MATCH=substring" >&2; exit 2; }
	@YFIXTURE="$(MATCH)" $(MAKE) --no-print-directory dev SUITES=native

## obf-audit   run the sealed-image checks with the C seed and packed compiler
obf-audit: ycc ytest
	./ytest obf </dev/null

## check       C seed builds NEW byte for byte, fast suites pass, then NEW
##             is compared with BASE (programs, instruction counts, timings)
check: cycc ytest $(BASE) $(NEW_DEP) lsp-grammar-check
	./ytest check $(BASE) $(NEW) $(or $(ROUNDS),3)

## rebless     native development bless: three generations, native/ycc fixtures;
##             60 s total budget (REBLESS_TIMEOUT). No C corpus sweep.
## rebless-full exhaustive C-seed self-compile + Linux/PE port gates;
##             independently compare C/Y std packs, 120 s budget (REBLESS_FULL_TIMEOUT)
rebless:
	timeout -k 5s $(REBLESS_TIMEOUT)s $(MAKE) --no-print-directory _rebless </dev/null

_rebless: ynew ytest
	YREF=$(CURDIR)/ynew YCC=$(CURDIR)/ynew CYCC=$(CURDIR)/ynew YQUIET=1 YPORT_SELF=0 ./ytest -j $(JOBS) native ycc </dev/null
	mkdir -p refs
	cp ynew refs/ycc.ref
	cd refs && sha256sum *.ref > SHA256SUMS
	cp ynew ycc
	@echo "blessed refs/ycc.ref $$(sha256sum refs/ycc.ref | cut -c1-16) (native; C audit: make rebless-full)"

rebless-full:
	timeout -k 5s $(REBLESS_FULL_TIMEOUT)s $(MAKE) --no-print-directory _rebless-full </dev/null

_rebless-full: cycc ytest
	@d=$$(mktemp -d -t y-rebless.XXXXXXXX) || exit $$?; trap 'rm -rf "$$d"' EXIT; \
	  echo "rebless-full: compile std once with C, then verify self-compilation and C/Y pack equality" && \
	  ./cycc --std-pack "$$d/c.pack" </dev/null && \
	  cat cycc "$$d/c.pack" > "$$d/cycc" && chmod 755 "$$d/cycc" && \
	  "$$d/cycc" $(YCC_VER_FLAG) --no-cache --gc=never -o "$$d/seed" src/y/ycc.y </dev/null && \
	  cat "$$d/seed" "$$d/c.pack" > "$$d/seedp" && chmod 755 "$$d/seedp" && \
	  "$$d/seedp" $(YCC_VER_FLAG) --no-cache --gc=never -o "$$d/self" src/y/ycc.y </dev/null && \
	  cmp "$$d/seed" "$$d/self" && \
	  "$$d/seed" --target=linux --gc=never -o "$$d/xstub" src/y/packstub.y </dev/null && \
	  "$$d/seed" --target=linux --arch=aarch64 --gc=never -o "$$d/astub" src/y/packstub.y </dev/null && \
	  printf 'YCCSTB2!%08d' "$$(stat -c%s "$$d/xstub")" > "$$d/stub" && \
	  cat "$$d/xstub" "$$d/astub" >> "$$d/stub" && \
	  "$$d/seed" --std-pack "$$d/std.pack" </dev/null && \
	  cmp "$$d/c.pack" "$$d/std.pack" && \
	  printf '%08dYCCSTUB1' "$$(stat -c%s "$$d/stub")" > "$$d/frame" && \
	  cat "$$d/seed" "$$d/stub" "$$d/frame" "$$d/std.pack" > "$$d/packed" && chmod 755 "$$d/packed" && \
	  CYCC="$$d/cycc" YREF="$$d/packed" YQUIET=1 YPORT_SELF=0 ./ytest -j $(JOBS) port pe-port </dev/null && \
	  mkdir -p refs && \
	  cp "$$d/packed" refs/ycc.ref && \
	  (cd refs && sha256sum *.ref > SHA256SUMS) && \
	  cp "$$d/packed" ycc && \
	  echo "blessed refs/ycc.ref $$(sha256sum refs/ycc.ref | cut -c1-16) (full C audit)"

## port-check  the C seed against ./ynew (lists only programs that differ)
port-check: cycc ytest ynew
	YREF=$(CURDIR)/ynew YQUIET=1 ./ytest -j $(JOBS) port

## corpus-diff fixtures, compiler units and src/y/ycc.y (or FILES="a.y b.y") that
##             BASE and NEW compile differently
corpus-diff: ytest $(BASE) $(NEW_DEP)
	./ytest corpus-diff $(BASE) $(NEW) $(FILES)

## compare     paired comparison; MODE=quick|full|calibrate|history, MATCH= or FILES=
## compare-test  statistics and isolated end-to-end comparison checks
.PHONY: compare compare-test
compare: ytest $(if $(filter calibrate history,$(MODE)),,$(BASE)) $(NEW_DEP)
	BENCH_MATCH="$(MATCH)" ./ytest compare $(BASE) $(NEW) $(or $(MODE),quick) $(or $(ROUNDS),6) $(FILES)
compare-test: ytest ynew
	./ynew test test/tools

## bench       paired timings, sizes and code inspection (ROUNDS minimum pairs)
## bench-ir    exact instruction counts of the compiles
## bench-project  meta cold/warm and regular edits: time, peak RSS, size, work reused
bench: ytest $(BASE) $(NEW_DEP)
	BENCH_MATCH="$(MATCH)" ./ytest bench $(BASE) $(NEW) $(or $(ROUNDS),6)
bench-ir: ytest $(BASE) $(NEW_DEP)
	BENCH_MATCH="$(MATCH)" ./ytest bench-ir $(BASE) $(NEW)
.PHONY: bench-project
bench-project: ytest $(NEW_DEP)
	./ytest bench-project $(NEW) $(or $(ROUNDS),5)

## web-release the browser release assets, built and checked (needs Bun):
##             WEB_OUT/ycc.wasm and WEB_OUT/ycc-web.js, named WEB_VERSION
WEB_OUT     ?= _check/web-release
WEB_VERSION ?= $(YCC_VERSION)
web-release: ycc
	./ycc run tools/web-release.y -- ./ycc "$(WEB_OUT)" "$(WEB_VERSION)" </dev/null
	bun src/web/test/release.test.mjs "$(WEB_OUT)/ycc-web.js"
.PHONY: web-release web-fuzz

## web-fuzz    compare native and wasm lowering (WEB_FUZZ_ARGS="-n 20 -j 2")
web-fuzz: ynew
	./ynew run tools/web-fuzz.y -- $(WEB_FUZZ_ARGS) ./ynew $(SEEDS) </dev/null

## web-browser the browser tests in headless Chromium and Firefox
web-browser: ycc ytest
	./ytest -j1 web-browser

## ── tests (./ytest; SUITES="port native" narrows, ./ytest list names them) ─
## test        the fast suites, with the built ./ycc
## test-slow   the slow ones (port sweeps, self-compile, kernel, Y-OS, lsp, gc stress, pack, pkg)
## test-all    both
## test-fast   fast suites with ./cycc and the current ./ynew, without requiring refs/
test: ycc ytest refs/ycc.ref
	YPORT_SELF=0 ./ytest -j $(JOBS) $(SUITES)
test-slow: ycc ytest refs/ycc.ref
	YPORT_SELF=0 ./ytest -j $(JOBS) slow
test-all: ycc ytest refs/ycc.ref
	YPORT_SELF=0 ./ytest -j $(JOBS) all
test-fast: export YREF ?= $(CURDIR)/ynew
test-fast: export YCC ?= $(CURDIR)/ynew
test-fast: cycc ynew ytest
	./ytest -j $(JOBS) $(SUITES)

## semantic-oracle   compare generated programs with a separate reference model
## cli-streams       check stdout, stderr and exit status independently
## audit-probes      compiler regression probes (PROBES="lifetime cache" selects a subset)
.PHONY: semantic-oracle cli-streams audit-probes
semantic-oracle: ynew
	./ynew run tools/semantic-oracle.y -- ./ynew </dev/null
cli-streams: ynew
	./ynew run test/cli/streams.y -- ./ynew </dev/null
audit-probes: ynew
	./ynew run tools/audit-probes.y -- $(foreach p,$(PROBES),--probe $(p)) </dev/null

## test-compile  compile and run one example with both compilers
test-compile: cycc ycc
	@d=$$(mktemp -d -t ycc-hello.XXXXXX) && \
	  ./cycc --gc=auto -o $$d/c test/y/examples/helloworld.y && $$d/c && \
	  ./ycc --gc=auto -o $$d/y test/y/examples/helloworld.y && $$d/y; rc=$$?; rm -rf $$d; exit $$rc

## asan / test-asan   sanitized cycc (every finding fatal) and the suites on it
ASAN_FLAGS = -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g
cycc-asan: bootstrap/ycc.c $(BOOT_RUNTIME) $(BOOT_HEADERS)
	$(GCC) -std=gnu99 -O1 -Itools/bootstrap -Isrc/c $(ASAN_FLAGS) bootstrap/ycc.c $(BOOT_RUNTIME) -lm -o cycc-asan
asan: cycc-asan
test-asan: cycc-asan ytest
	ulimit -s 65536; CYCC=$(CURDIR)/cycc-asan YCC=$(CURDIR)/cycc-asan ASAN_OPTIONS=detect_leaks=0 \
	    ./ytest $(SUITES_ASAN)

## valgrind    memcheck errors in the generated C seed
valgrind: cycc
	@d=$$(mktemp -d -t cycc-vg.XXXXXX) && \
	  valgrind --error-exitcode=1 --quiet ./cycc --gc=auto -o $$d/out test/y/examples/helloworld.y; rc=$$?; rm -rf $$d; exit $$rc

.PHONY: harden-test
## harden-test inspect native hardening and exercise fault paths on Linux x86-64
harden-test: ynew
	./ynew run test/harden.y -- ./ynew </dev/null

## asm-check   GNU as reads src/y/arch/*.s (fragments, so `$a-b` length
##             immediates are normalised first; undefined labels are not its job)
asm-check:
	@command -v as >/dev/null 2>&1 || { echo "asm-check: no GNU as, skipped"; exit 0; }
	@d=$$(mktemp -d -t asm-check.XXXXXX); rc=0; for f in $(ARCH_SRCS); do \
	    sed -E 's/\$$[A-Za-z_0-9]+-[A-Za-z_0-9]+/$$0/g' $$f > $$d/a.s; \
	    if as -o /dev/null $$d/a.s 2>$$d/err; then echo "  ok   $$f"; \
	    else echo "  FAIL $$f"; sed 's/^/    /' $$d/err; rc=1; fi; \
	  done; rm -rf $$d; \
	  if [ $$rc = 0 ]; then echo "asm-check: GNU as reads every arch .s file"; fi; exit $$rc

## ── formatting, language server, docs ────────────────────────────────────
## fmt         format src/y, src/y/std and src/y/lsp in place
## fmt-check   idempotence over the tree (the gate) + the fixed-point count
fmt: cycc ytest
	./ytest fmt
fmt-check: cycc ytest
	./ytest fmt-check

## lsp-ext / lsp-vsix / lsp-e2e   the VS Code extension (needs bun), its
##             package, and the server driven as a process
## lsp-grammar / lsp-grammar-check  refresh or verify the editor vocabulary
lsp-grammar lsp-grammar-check: ynew
	./ynew run src/tools/lsp/vscode-y-lang/grammar.y -- src/tools/lsp/vscode-y-lang/syntaxes/y.tmLanguage.json $(if $(filter lsp-grammar-check,$@),--check,) </dev/null
.PHONY: lsp-grammar lsp-grammar-check compiler-docs compiler-docs-check

lsp-ext: lsp-grammar
	cd src/tools/lsp/vscode-y-lang && bun install --frozen-lockfile && bun run compile
VSIX_OUT ?=
lsp-vsix: lsp-ext
	cd src/tools/lsp/vscode-y-lang && \
	  bunx --bun @vscode/vsce@4.1.1 package --no-dependencies --no-git-tag-version --allow-missing-repository $(if $(VSIX_OUT),--out "$(abspath $(VSIX_OUT))")
lsp-e2e: ycc ytest
	./ytest lsp-e2e

## compiler-docs         generate docs/compiler/generated from the compiler schemas
## compiler-docs-check   fail if those generated pages are stale
COMPILER_DOC_OUT = docs/compiler/generated
compiler-docs: ynew
	./ynew run src/tools/compiler_docs.y -- $(COMPILER_DOC_OUT) </dev/null

compiler-docs-check: ynew
	@d=$$(mktemp -d -t y-compiler-docs.XXXXXXXX) || exit $$?; trap 'rm -rf "$$d"' EXIT; \
	  ./ynew run src/tools/compiler_docs.y -- "$$d/generated" </dev/null || exit $$?; \
	  diff -ru $(COMPILER_DOC_OUT) "$$d/generated" || { \
	    echo "compiler-docs-check: generated pages are stale; run 'make compiler-docs'"; exit 1; }

## book        build the unified Handbook + Reference web site (docs/build/site)
## book-web    include this checkout's browser compiler and a self-contained HTML book (needs Bun)
## book-check  verify Handbook examples and standard library coverage
## book-pdf    build docs/build/handbook.pdf from docs/book/*.md (needs tectonic)
.PHONY: book book-web book-previews book-check book-pdf
BOOK_PREVIEWS = _check/book-previews
BOOKGEN = ./ycc run src/tools/bookgen.y --

book: ycc
	$(BOOKGEN) --out docs/build/site --tex docs/build/handbook.tex </dev/null

book-previews: ycc
	./tools/check-book.sh --previews "$(BOOK_PREVIEWS)"

book-web: book-previews web-release
	$(BOOKGEN) --previews "$(BOOK_PREVIEWS)" --engine "$(WEB_OUT)/ycc-web.js" --standalone docs/build/handbook.html </dev/null
	bun tools/check-book-site.mjs "$(BOOK_PREVIEWS)"

book-check: ycc
	./tools/check-book.sh

book-pdf: book-previews
	@command -v "$(TECTONIC)" >/dev/null 2>&1 || test -x "$(TECTONIC)" \
	  || { echo "make book-pdf: tectonic is required"; exit 1; }
	@mkdir -p docs/build
	@set -e; d=$$(mktemp -d "$(CURDIR)/docs/build/handbook.XXXXXXXX"); trap 'rm -rf "$$d"' EXIT; \
	  $(BOOKGEN) --previews "$(BOOK_PREVIEWS)" --out "$$d/site" --tex "$$d/handbook.tex" </dev/null; \
	  (cat docs/src/_preamble.tex "$$d/handbook.tex" docs/src/_postamble.tex \
	    | "$(TECTONIC)" --outdir "$$d" --keep-logs -); \
	  if grep -E '^! |^(Overfull|Underfull) \\hbox|^Overfull \\vbox' "$$d/texput.log"; then exit 1; fi; \
	  mv "$$d/handbook.tex" docs/build/handbook.tex; \
	  mv "$$d/texput.pdf" docs/build/handbook.pdf

## docs        the manual, docs/build/manual.pdf (needs tectonic; fails on any
##             LaTeX error or over/underfull box)
DOC_OUT = docs/build
DOC_PDF = $(DOC_OUT)/manual.pdf
DOC_LOG = $(DOC_OUT)/manual.log
# `tectonic` may live in ~/.local/bin without being on PATH (a per-user
# install); prefer PATH, then that location.
TECTONIC ?= $(shell command -v tectonic 2>/dev/null || { [ -x "$$HOME/.local/bin/tectonic" ] && printf '%s\n' "$$HOME/.local/bin/tectonic"; })
docs: $(DOC_PDF)
$(DOC_PDF): $(wildcard docs/src/*.tex) docs/Tectonic.toml
	@command -v "$(TECTONIC)" >/dev/null 2>&1 || test -x "$(TECTONIC)" \
	  || { echo "make docs: no tectonic, skipped"; exit 0; }
	@mkdir -p $(DOC_OUT)
	cd docs/src && (cat _preamble.tex index.tex _postamble.tex \
	    | "$(TECTONIC)" --outdir $(CURDIR)/$(DOC_OUT) --keep-logs -) \
	  || { echo "make docs: tectonic failed; its diagnostics are above"; exit 1; }
	@mv $(DOC_OUT)/texput.pdf $(DOC_PDF)
	@mv $(DOC_OUT)/texput.log $(DOC_LOG)
	@! grep -q '^! ' $(DOC_LOG) || { echo "make docs: LaTeX errors, see $(DOC_LOG)"; exit 1; }
	@! grep -qE '^(Overfull|Underfull) \\hbox' $(DOC_LOG) || { echo "make docs: over/underfull \\hbox, see $(DOC_LOG)"; exit 1; }
	@echo "manual: $(DOC_PDF) ($$(stat -c%s $(DOC_PDF)) bytes), no errors and no warnings"

clean:
	rm -f src/c/*.o ycc-aarch64 cycc cycc.exe cycc-asan ycc ynew ytest a.out
	rm -f _ycc _ycc0 _ycc0.pack _ycc0.stub _ycc0.stub.len ycc.pack ycc.stub ycc.stub.len _ynew1 _ynew2 _ynew3 _ynewp _ynewp.pack _ynewp.stub _ynewp.stub.len _rb1 _rb2 _rbp _rbp.pack _rbp.stub _rbp.stub.len
	rm -rf _check build docs/build os/build

.PHONY: all help clean ycc pack-bench aarch64-test pe-test pe-cycc os run-os run-os-gui \
        obf-audit check rebless rebless-full _rebless _rebless-full port-check corpus-diff bench bench-ir \
        web-browser test test-slow test-all test-fast test-compile asan test-asan valgrind asm-check \
        fmt fmt-check lsp-ext lsp-vsix lsp-e2e docs \
        c-bootstrap c-bootstrap-test c-bootstrap-smoke c-bootstrap-gc bootstrap-update

YDF_DIR ?= ../ydf
QEMU_AARCH64 ?= qemu-aarch64
.PHONY: ydf-test
## ydf-test    build and test the sibling Linux disk reporter on both architectures
ydf-test: ynew
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	for arch in x64 aarch64; do \
	  runner=""; if [ "$$arch" = aarch64 ]; then runner="$(QEMU_AARCH64)"; fi; \
	  for src in src/main tests; do \
	    ./ynew --gc=auto --no-raw --target=linux --arch="$$arch" -o "$$tmp/$${src##*/}" "$(YDF_DIR)/$$src.y"; \
	  done; \
	  echo "ydf on $$arch"; timeout 30 $$runner "$$tmp/tests"; \
	  timeout 10 $$runner "$$tmp/main" --help >/dev/null; \
	  timeout 10 $$runner "$$tmp/main" --mounts --ascii --no-color >/dev/null; \
	  status=0; $$runner "$$tmp/main" --invalid >/dev/null 2>&1 || status=$$?; test "$$status" = 2; \
	done
