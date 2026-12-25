# Records & Maps

Records group named fields structurally. Both records and arrays are reference values.

## Structural records and aliasing

Two record types with the same field names and types are compatible. Assigning `let s = r;` aliases the same underlying record rather than cloning it:

```y,runnable
let r = { nums: [1, 2] };
let s = r;
s.nums += 3;
println("r.nums =", r.nums);
println("s.nums =", s.nums);
```

## Type aliases and `extends`

Name a record shape with `type`. Use `extends` to compose record fields from one or more parent types:

```y,runnable
type Entity = { id: long };
type Named = { name: str } extends Entity;

def describe<T: Named>(x: T) -> str {
    f"#{x.id} {x.name}"
};

let u = { id: 7, name: "Ada" };
println(describe(u));
```

## Maps

Maps associate string keys with values of a uniform type using `{ "key": value }` syntax:

```y,runnable
let ports: { str => long } = { "http": 80, "https": 443 };
ports["ssh"] = 22;
println("https:", ports["https"], "ssh:", ports["ssh"]);
```
