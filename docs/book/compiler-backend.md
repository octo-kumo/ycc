# From Checked Expressions to Machine Code

Return to `trace.y` from the [front end](compiler-front-end.md). We know that `twice` accepts and returns a long. Now ask where the argument lives, which instruction performs the multiplication and who returns to the caller. The listings below are for Linux x86-64. Labels, addresses and instruction choices can change across builds.

## Read one function, not the whole listing

```sh
./ycc --target=linux --arch=x64 --dump=ir trace.y
```

Find the function whose label contains `twice`. In this build the relevant lines are:

```text
yfn_2_twice$1:
    push %rbp
    mov %rsp, %rbp
    mov 16(%rbp), %rcx
    mov $2, %rax
    imul %rcx, %rax
yL_3_0:
    mov %rbp, %rsp
    pop %rbp
    ret $8
```

The syntax puts the source before the destination. The first two instructions save the previous frame pointer and establish a frame. The return address and saved frame pointer occupy the first two words relative to it. The argument is at offset 16. The helper reads it into `%rcx`, loads 2 and multiplies. `%rax` carries the answer.

The epilogue restores the stack and frame pointer. Here `ret $8` removes the one argument word in addition to returning. This is a Y call in this listing, not a prescription for calling arbitrary system libraries.

## Find the caller

Find `_start` in the same dump. Follow the constant 3 into the global for `count`. The caller pushes that value, calls the helper, pushes its result and calls the runtime printer for a long. You will also see initialization and exit code. Top-level statements run without a user-defined `main` because the compiler emits an entry body for them.

`compile_unit` in `native.y` collects globals, hoists functions and assigns labels. `emit_one_fn` emits one body. The dispatch generated through `native_dispatch.y` chooses a lowering routine for each node, for example `gen_bin` or `gen_call`. A unit can share definitions and checked facts. Each function needs separate frame, cleanup, loop and temporary-buffer state. Otherwise a nested function could accidentally branch to its caller's loop exit.

## Look behind the mnemonic

The dump resembles assembly but the compiler is not passing that text to an external assembler. `ir.y` represents an instruction as eight words in a flat long array.

```text
word       0         1         2       ...       7
meaning    form      operand   operand ...       operand
```

The form specifies the meanings of the remaining words. Labels, source locations and raw text references also have item codes. `ir_schema.y` defines instruction forms, `ir_forms.y` supplies generated constants and `docs/compiler/generated/ir.md` lists the operand kinds.

This is machine-oriented IR. It already expresses registers, flags and addresses, not just arithmetic expressions. The x86-like spelling does not limit the program to x86: the AArch64 and web backends also consume these operations.

## Ask which checks are justified

```y,runnable
def sum(xs: [long]) -> long {
    let n = 0
    for i in 0..xs.length { n += xs[i] }
    n
}
println(sum([2, 3]))
```

```output
5
```

The index is nonnegative and below the original length. To use that fact at the load, the compiler must also know that nothing shrank the array or changed the index. A call through an alias can matter. The emitter uses a range proof only where it remains valid. A bounds check is not redundant just because the expression looks familiar.

The same issue occurs in `emit_collections.y`. A filter followed by a map can become one traversal when the scalar callbacks can safely interleave. A callback that prints or changes a captured value can make two passes observably different from one.

## Compare optimization stages

```sh
./ycc --dump=ir trace.y > before.txt
./ycc --dump=ir-opt trace.y > after.txt
diff -u before.txt after.txt
```

An unchanged multiplication is a legitimate result. Ignore the descriptive header when comparing instructions. Try `--optimize=size` with the second dump. The policy depends on architecture as well as optimization goal.

A rewrite of adjacent instructions may change a register or a condition flag. Even when the visible result in `%rax` is identical, a following branch can still consume an earlier comparison. Operand access and implicit flag effects in the schema help `optimize.y` decide whether such a change is valid.

## Link the reachable work

A compiled `Unit` stores exported information, bodies, label names, constants and effect summaries. `linker.y` follows references from required entries, prunes unused work and relabels retained pieces so independently compiled units can coexist. Runtime assembly is split into blocks; a linked `LinkPart` can carry IR or text.

`--dump=ir-opt` shows optimized unit bodies. To inspect the linked program with its required runtime, use:

```sh
./ycc --emit=asm trace.y > trace.s
```

Search for `twice` instead of starting at the first line. The write and print routines can appear before the user's function. Try removing the print and observing which runtime blocks are no longer needed.

## Check one runtime dependency in isolation

How can a program using a whole library work when a program using only one function fails to link? Consider the [in-place scaling example](std-math.md). Save this smaller program as `scale.y`.

```y,runnable
import std.math;
let values = [1.0, 2.5]
math.fscale(values, 100.0)
println(values)
```

```output
[100.000000, 250.000000]
```

```sh
./ycc --emit=asm scale.y > scale.s
grep y_scale scale.s
```

Look for both the use and the definition. On x86-64 these include:

```text
y_scale:
    call y_scale
```

In `std/math.y`, `fscale` calls a native declaration whose runtime label is `y_scale`. The body lives in `arch/math.s`. The linker asks `uses_math` in `native.y` whether to include that assembly. The selector compares lengths before comparing names. Count the seven characters, including the underscore.

An earlier version checked this name only among **eight**-character labels. The call survived but its definition did not. A second math call could pull in the same assembly and hide the omission. That is why `test/y/native/t496_math_scale.y` tests this one operation on its own. A numerical result test and a dependency test ask different questions.

## Resolve branch distances

On x86-64 the size of a jump can depend on how far it travels. Its size also changes where later labels land. Imagine a short branch barely within reach that jumps over another branch. Growing the inner branch can put the outer target out of reach.

In `asm.y` the assembler records items, labels and fixups. A fixup is a location whose final numerical value depends on layout. `asm_relax` starts eligible branches short. A round measures all displacements against one layout, grows the necessary branches and updates affected label offsets. The next round checks the resulting layout. A bounded fallback grows remaining short branches rather than leaving invalid offsets. Final placement also has to keep debug locations aligned.

Read `test/y/ycc/test_asm_relax.y` for boundary cases. To diagnose a jump bug, compare its target before and after placement rather than assuming the parser emitted the wrong branch.

## Inspect actual bytes

On a Linux x86-64 host with binutils:

```sh
./ycc --target=linux --arch=x64 -g trace.y -o trace
objdump -d trace
readelf -h -l trace
```

In the inspected build the multiplication disassembles as:

```text
48 0f af c1     imul %rcx,%rax
```

The bytes come from `enc64.y`. The prefix selects 64-bit operands, the operation bytes specify multiplication and the final byte selects registers. The corresponding AArch64 implementation in `enc_a64.y` lowers the shared forms to a different instruction set. Do not compare bytes across architectures; compare observable behavior.

## Write an executable

Assembly supplies code, read-only data, writable storage requirements, relocations and optional symbols. `elf.y` writes Linux ELF, `pe.y` writes Windows PE32+ and `kelf.y` writes the kernel image. A writer must place the entry point inside the loaded code and distinguish file size from memory needed for zero-initialized data.

Compare a normal ELF with the `-g` build using `readelf -S`. A normal Y executable can omit the section table. The loader uses program headers, which remain visible with `readelf -l`. Debug builds add symbols, sections and DWARF information from `dwarf.y`. A missing section table alone is not evidence that the output is corrupt.
