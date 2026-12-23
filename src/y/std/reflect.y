// reflect -- what `type(T)` says about a type.
//
// `type(T)` is built in and needs no import. Import this module to name its
// result, for example as a parameter:
//
//   import reflect;
//   def getters(t: reflect.Type) -> str { ... }
//   ... getters(type(Config)) ...

/** A type as `type(T)` describes it.

`name` is the type as the asking file writes it. `kind` is one of int, float,
bigint, bool, str, void, array, map, option, tuple, record, packed, union, enum,
function and pointer.

`of` holds the types it is made from: an array's or an option's element, a map's
key and value, the members of a tuple or a union, a function's parameters and
then its result, what a pointer points at.

`fields` and `cases` are filled in for `T` itself. A declared type inside it has
its name and kind only: ask for its own `type(T)`. */
type Type = { name: str, kind: str, of: [Type], fields: [Field], cases: [Case] };

/** A field of a record or an enum case. `optional` means a literal may leave it out. */
type Field = { name: str, type: Type, optional: bool };

/** A case of an enum, with the fields all cases share first. The enum's own
`fields` are the shared ones. */
type Case = { name: str, fields: [Field] };

export { Type, Field, Case };
