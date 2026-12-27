# Data and algorithms

Use `import std.json;` etc. Calls under a module heading take that prefix.

## json

```y
import std.json;
type User = { name: str, active?: bool }
match json.parse("{\"name\":\"Ada\"}", 4096) {
    { error } => eprint(f"{error.start} {error.message}\n"),
    { value: doc } => {
        match json.decode<User>(doc) {
            { value } => println(value.name),
            { error } => eprint(f"{error.path} expected {error.expected}\n")
        }
    }
}
```

- Separate syntax errors (byte interval `[start,end)`) from schema errors. Decode exact Y records, enums, arrays, maps keyed by strings or a field-less enum, options, str/bool/byte/long/float, including types that contain themselves. Extra keys ignored, missing optional fields → none. `json.encode(x)` → Val, `json.stringify(x)` → str. Options encode as payload or null.
- Dynamic `let doc = json{name: "Ada", tags: [1, null], count: (n+1)};` or `json[...]` → Val. Keep the sigil adjacent. `doc.name`, `doc[key]`, `doc[0]` → Val?. Missing differs from present `json.is_null(v)`. `v.as_str()`, `as_long`, `as_float`, `as_bool`, `as_arr`, `as_obj` return options. `doc.get_str(key,default)` and `get_long` fall back.
- `pretty(v,2,true)` sorts keys, `same(a,b)` compares trees. `checked_stringify(v)` → `Result<str, json.Error>` rejects malformed values.

## sort, collections and sync

```y
import std.sort;
import std.collections as c;
let rows = [{score: 1}, {score: 3}];
println(sort.by(rows, (a,b) => a.score > b.score));
let h = new c.Heap<long>((a,b) => a < b);
h.push(4);
println(h.pop())
```

- `sort.asc(xs)`, `desc(xs)`, `by(xs,less)` make stable copies. Supply a strict **bool** comparison here. Heap `h.peek()` and `h.pop()` return `T?`. Keep ordering fixed.
- `new c.Queue()`, `q.push(key,val)`, `q.pop()` → optional minimum-key long pair. `new c.Deque<T>()` for FIFO/double-ended queues, `new c.BitSet(nbits)` (`len()` is bit capacity, `count()` is popcount). Disjoint sets via `new c.DSU(n)`, `d.union(a,b)`, `d.same(a,b)`, `d.size(a)`.
- `import std.sync;` provides `new sync.Chan<T>(cap)` (`send`/`recv`/`close`) and `new sync.SyncMap<K, V>()`.

## algo

- Ascending [long] → `lower_bound(a,x)` first ≥, `upper_bound(a,x)` first >, `bsearch(a,x)` first equal or -1. `dedup(a)` collapses runs. `prefix_sums(a)`, `rotate(a,k)` left, `kth_smallest(a,k)` zero-based → long?, `lis(a)` length. Strings → `edit_distance(a,b)`, `lcs(a,b)`, `kmp(text,pattern)` indices.
- Adjacency lists [[long]], nodes from zero. `bfs(adj,start)`, `dijkstra(adj,weights,start)` give distances (-1 unreachable), parallel nonnegative weights. `shortest_path(adj,weights,s,t)` → [long]. `toposort(adj)` → order or none on cycles. `primes(n)` through n, `factorize(n)`, `choose(n,k)` → long?.

## Numbers

- `math.min`, `math.max`, `math.abs` and `math.clamp` use the same promotion rules as the prelude. Select a callback with matching inputs and result, all `long`, `u64`, `float` or `bigint`.
- `math.add_checked(a,b)` → long? (none on overflow), also sub/mul and `_saturating` variants. `gcd`, `lcm`, `isqrt`, `popcount`. Floats → `math.pi`, `sqrt`, `hypot`, `sin`, `cos`, `atan2(y,x)`, `exp`, `log`, `pow(x,y)`, `floor`, `ceil`, `round`, `is_finite`, `is_nan`. [float] → `fsum`, `fmean`, `fvariance`, `fdot(a,b)`. `math.fscale(a,k)` and `math.faxpy(a,k,b)` mutate `a`: multiply by `k` or add `k*b` element by element. Keep paired arrays the same length.
- `bigint.from_bytes_be(b)`, `to_bytes_be(x,n)` (low n magnitude bytes), `byte_len(x)`. Reproducible randomness via `let r = random.seeded(42);`, `random.below(r,n)` excludes n, `range(r,lo,hi)` includes hi, `chance(r,pct)` → bool.

## Binary

- `struct.pack("u32be,i16le",[42,-2])` → [byte], `unpack(fmt,b)` → [long]. `u16le(n)`, `get_u16le(b,offset)` and i/u 8/16/32/64 (no suffix for 8). Check length first. `b64_encode(b)`, `b64_decode(s)` (skips nonalphabet, stops at =).
- `zlib.compress(b)` ↔ `decompress(b,limit)`, `gzip` ↔ `gunzip`, raw `deflate` ↔ `inflate`. Decoders return `Result<[byte], zlib.Error>`. Bound the expanded byte count and handle `{ error: e }`. `crc32(b)`, `adler32(b)`.
