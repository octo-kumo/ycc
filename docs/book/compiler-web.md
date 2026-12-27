# Lowering to WebAssembly

A web build starts with the same checked expressions and shared machine IR as a native build. The target then has to solve two problems: how to express the program's control flow in WebAssembly and how to supply services outside WebAssembly.

## Inspect the module

With `trace.y` from the first compiler chapter:

```sh
./ycc --target=web --emit=wasm trace.y -o trace.wasm
./ycc --target=web --emit=wat trace.y > trace.wat
```

Read the first line of the listing. It describes a debugging view, **not** a round-trip text format. Look for the type, import, function, table, memory, export, code, data and custom sections. The emitted binary is what the host actually loads.

To run that module from the checkout with a supported Node runtime:

```sh
node --disable-wasm-trap-handler src/web/yhost.js run trace.wasm
```

The answer should still be 6. If you can run a native program but not the web program, find out first whether the difference is compilation, module loading or execution.

## Classify labels before lowering

`wasm_link.y` receives linked parts. It reuses parsing for assembly operands and directives. Some labels identify code while others identify embedded data. A branch needs a code destination. A string reference needs an address in memory. Treating every label as the same kind of integer would mix these up.

The linker builds a data image and resolves relocations. It also breaks the instruction stream into **chunks** and **cases**. One chunk represents a Y function. Cases represent places where control can enter or resume, including labels and return points after calls.

## Keep code addresses apart from data

The web target uses 32-bit linear-memory addresses but Y values can occupy 64 bits. A code address is encoded as a token with a high tag and fields for chunk and case.

```text
token = 2^40 + (chunk << 20) + case
```

This is mathematical notation for the layout, not an expression to paste into Y: `^` in Y is bitwise XOR. The high tag keeps a code token outside the wasm32 data address range. The case field tells a resumed function where to continue, rather than merely which function to enter.

## Turn jumps into structured control flow

`wasm_lower.y` translates machine operations. A backward edge can become a loop. A forward branch can leave a structured block. A branch table is needed for entries that can be reached from outside the local flow, such as returns and host resumes.

Consider a compare followed by a conditional branch. The pair can often become one WebAssembly comparison. If another case can observe the flags, that state has to survive. This is the same fundamental question as in native optimization: what can later code still observe?

A chunk uses local variables for registers while running. It need only load registers it may read before overwriting, and save registers that changed. Transfers between chunks use tail calls. The Y program's stack lives in linear memory rather than consuming a new JavaScript frame for every Y call. `wasm_enc.y` encodes the resulting module.

## Hand control to the host

The module exports `memory` and `resume`. The `yweb` custom section describes the ABI, stack and data boundaries, heap start, entry token and capabilities. The host can reject an unsupported ABI before running the program.

For the original print call, the arithmetic belongs inside the module. The request to write bytes crosses the host boundary. The host answers, and execution can resume at the saved continuation. A host bug is different from an application trap or a normal nonzero exit.

## Switch between green threads

The runtime in `src/web/core.js` schedules work at service calls and fuel stops. Fuel is a work budget that lets a computation return control even without an I/O call. `set_fuel` sets that budget, `why` exposes the yield reason and `set_why` lets the host set it before resumption.

A suspended thread needs more than its next instruction. `ctx_save` and `ctx_load` transfer registers and flags through a 512-byte context. The scheduler can park a thread waiting for input and let another continue. That is not a guarantee of parallel execution on separate CPU cores.

## Locate external behavior

The descriptor and filesystem layer in `src/web/vfs.js` serves both page and Node hosts. Node can reach real files through its backend. A page uses virtual files, bundled assets and configured persistent storage. Input, output, canvas and audio also depend on the host. If arithmetic agrees on both hosts but a file cannot be found, inspect the mount and working directory before changing code generation.

## Run a compiler in a page

The handbook's Run button needs two different WebAssembly programs: a compiler and the reader's compiled output. `make web-release` builds the compiler for the web, attaches its pack and produces `ycc-web.js` with the embedding runtime. The book loads that release, compiles the example, then runs the result with the program host.

A checked-out handbook can be newer than a cached release. Test a matching local engine when investigating discrepancies. The instructions in `docs/book/README.md` explain the local engine URL.

## Verify a lowering change

A useful differential test keeps the source and inputs fixed and compares native and web observations. Avoid platform-dependent values such as paths, clocks and host names. Test both outcomes of a comparison, values near integer boundaries and a call that must return into the middle of a function. After changing `wasm_lower.y`, run `tools/web-fuzz.py`: it compares registers and memory as well as visible output.
