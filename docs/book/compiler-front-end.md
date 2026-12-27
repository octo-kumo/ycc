# From Source Text to a Typed Program

A compiler is easier to study when you know what each intermediate answer should contain. In this part we will follow one program. Keep the source unchanged at first. The examples use a compiler from the checkout. Unless otherwise noted, file names such as `parser.y` refer to `src/y/`.

## Choose a small specimen

Save the following three lines as `trace.y`. They give us a declaration, an operator, a parameter, a top-level binding and a call. There are no imports to obscure the first listing.

```y,runnable
def twice(n: long) -> long { n * 2 }
let count = 3
println(twice(count))
```

```output
6
```

Run `./ycc run trace.y`. The answer, 6, is our first check. A compiler can produce many different correct instruction sequences. The behavior is the part that must not change.

## Separate the driver from the passes

The entry in `ycc.y` reads the command, chooses options and decides whether the caller wants a check, a dump, a file or a run. The native pipeline in `native.y` prepares units and coordinates the passes. A dump asks that pipeline for one intermediate product. It is not a second implementation of the language.

```sh
./ycc --emit=source trace.y
```

Nothing interesting needs to expand for this file. This is a useful baseline. For a file with a generator, compare this text to the handwritten input before investigating tokens.

## Expand the right source

An importing file, its sibling modules and its package dependencies do not all become one undifferentiated string. The resolver in `resolve.y` follows source imports and splices local source into the appropriate unit. Separately compiled dependencies supply interfaces and bodies. A packed standard module need not be parsed from disk for every user program.

`meta.y` expands meta blocks before ordinary parsing. Each splice can add or remove lines. An `Origin` map relates lines in the expanded input back to the path and line the programmer can edit. This is why an AST dump may give a position in the combined text while a diagnostic points into a sibling file.

**Experiment.** Compile the two files from [Modules and Packages](08-modules-and-packages.md) and inspect their expanded source. Misspell a name inside the helper, then check the main file. The important test is whether the reported file and line lead back to the edit.

## Read the token stream

```sh
./ycc --dump=tokens trace.y
```

The first tokens include the following. Columns identify the beginning of a token.

```text
1:1  kw      "def"
1:5  id      "twice"
1:10  punct   "("
1:11  id      "n"
```

`lexer.tokenize` in `lexer.y` converts bytes to a sequence of `Tok` records. The tag distinguishes a keyword from an identifier. The spelling alone cannot tell you that `twice` will be a function. That requires the neighboring tokens and the grammar.

The record also carries byte offsets, line, column and a newline flag. Comments do not become ordinary compiler expressions. The language server uses `tokenize_lsp` to retain comments and source spans useful to an editor. This book uses that same token stream for standard-library declarations.

**Experiment.** In a copy of the file, insert a comment before `n * 2`. Compare columns before and after. The syntax should still describe the multiplication, but the source position can move independently of its meaning.

## Recover the tree

```sh
./ycc --dump=ast trace.y
```

At the root look for `Block 3 statement(s)`. The first child is a declaration named `twice` whose value is a function. Inside its body look for `Binary "*"`. That node has two children: a read of `n` and the literal `2`. The last statement contains one call inside another. It must evaluate `twice(count)` before printing its result.

`parser.parse_program` in `parser.y` is a recursive-descent parser. Each routine consumes part of the token stream and hands back structure and a position to continue from. Parentheses and precedence determine that structure; parentheses need not remain as nodes once the grouping is known.

```y,runnable
println(1 + 2 * 3)
```

```output
7
```

For this expression, predict the outer operator before dumping the AST. It is addition. Parenthesize the addition instead and multiplication moves to the root. If the tree is already wrong, changing machine instructions is too late.

## Find the node definition

`ast_schema.y` describes the node alternatives. `ast_nodes.y` uses generated definitions to represent these forms as a union of concrete shapes. A tag identifies which shape is valid. The type model is organized similarly through `type_schema.y` and `type_nodes.y`. The generated tables in `docs/compiler/generated` are useful when a pass mentions an unfamiliar tag.

Keep three notions separate: the token `*`, the syntax node for multiplication and its eventual numeric result type. A token is not a type, and a syntax node alone does not specify the machine instruction.

## Give each binding an identity

```sh
./ycc --dump=renamed trace.y
```

In this checkout the declaration is `twice$1`, its parameter `n$2` and the variable `count$3`. The call uses the same resolved name as the declaration. Numbers can shift when declarations change; matching the use to its binding is the invariant.

The driver normalizes legacy namespace-qualified types with `strip_ns`. `rename.rename_program_x` walks scopes, assigns unique names and follows aliases. It also merges inherited fields and checks conflicting definitions. Member access can still depend on the receiver's type. Overload candidates must not be thrown away just because they share a spelling.

```y,runnable
def left(n: long) { n + 1 }
def right(n: long) { n - 1 }
println(left(4), " ", right(4))
```

```output
5 3
```

Both parameters are spelled `n`. In the renamed tree they must have different identities. Each read should point to the parameter in its own function. This is the first dump to check when shadowing appears to select the wrong variable.

## Infer what was omitted

Try removing `: long` from the original parameter. Literal defaults can establish types immediately. For remaining missing types, `infer_params.y` considers body hints and literal arguments at calls to the resolved function. Renaming matters: a call to another function named `twice` should not supply a hint here. A callback's expected type is another source of information.

An omitted type with no usable evidence is not a request for dynamic dispatch. Give the compiler an annotation. An explicit type also documents which inputs callers may depend on.

## Inspect checked bindings

```sh
./ycc --dump=types trace.y
```

```text
twice$1 : (long) -> long
n$2 : long
count$3 : long
```

`types.check_unit` collects top-level signatures before checking uses. It checks arguments, receivers, conversions, assignments, branch types and the rest of the body. `generics.y` proposes specializations; checking chooses the applicable overload and records the target. Emission should not have to repeat overload resolution.

The dump is a convenient list of bindings. It is **not** all the information that checking produced. The next chapter explains why later passes need facts about individual expressions as well.
