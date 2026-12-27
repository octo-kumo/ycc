# std.reflect — Inspect a type

Use `typeof(value)` to ask about a particular expression. Use `type(T)` to obtain a description of a type. Neither builtin needs an import. The module gives that description a name so you can pass it to ordinary functions.

## Inspect the outer kind

```y,runnable
import std.reflect;
def describe(t: reflect.Type) -> str { t.kind }
println(describe(type([long])))
```

```output
array
```

The kind groups related types. The `name` field instead describes the type as named by the asking file. Neither tells you the length of a particular runtime array.

## Read record fields

```y,runnable
import std.reflect;
type Contact = { name: str, phone?: str }
let info: reflect.Type = type(Contact)
for field in info.fields {
    println(field.name, " optional=", field.optional)
}
```

```output
name optional=false
phone optional=true
```

The second field may be omitted from a literal. A required field whose value happens to be an option is different. `field.type` describes its type. A nested declared type carries just its name and kind; ask for `type(Nested)` to inspect its own fields.

## Follow component types

```y,runnable
import std.reflect;
let info: reflect.Type = type({str => long})
for part in info.of { println(part.name) }
```

```output
str
long
```

For a map the key comes first and the value second. An array or option has one element type. A function lists parameters followed by its result. A tuple or union lists the members.

## List enum cases

```y,runnable
import std.reflect;
enum Event { Begin, End { code: long } }
let info: reflect.Type = type(Event)
for variant in info.cases {
    println(variant.name, ": ", variant.fields.length)
}
```

```output
Begin: 0
End: 1
```

Each case describes its fields, including shared ones first. The type's own `fields` describes just the shared fields. You can inspect a case without manufacturing an instance.

## Generate one accessor

This local example uses a [code quote](11-metaprogramming-and-compiler.md). The generator reads the first field name, then emits a function accessing that field.

```y,native
import std.reflect;
type Contact = { name: str, phone: str }
def accessor(t: reflect.Type) -> str {
    let field = t.fields[0].name
    ${ def first(v: #{t.name}#) { v.#{field}# } }$
}
#{ accessor(type(Contact)) }#
#{ ${ println(first({ name: "Ada", phone: "123" })) }$ }#
```

```output
Ada
```

Inspect `--emit=source` before changing the type. This generator assumes a nonempty record. A general generator should check the kind and the field count before indexing.
