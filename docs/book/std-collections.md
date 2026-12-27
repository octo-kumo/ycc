# std.collections — Choose a collection

Choose a container by the question you ask most often. A FIFO answers “who arrived first?” A priority queue answers “what should run next?” An ordered map answers “which key comes next?” Their names alone can be misleading.

## Queue in arrival order

```y,runnable
import std.collections;
let jobs = new collections.Deque<str>()
jobs.push_back("first")
jobs.push_back("second")
println(jobs.pop_front() ?? "empty")
```

```output
first
```

A deque has two ends. Add at the back and take from the front for FIFO. Take from the back for a stack instead. `front` and `back` inspect without removing. All four reads can report absence.

## Visit both ends without removal

```y,runnable
import std.collections;
let jobs = new collections.Deque<str>()
jobs.push_back("normal")
jobs.push_front("urgent")
println(jobs.front())
println(jobs.back())
println(len(jobs))
```

```output
urgent
normal
2
```

The order is urgent then normal, and the length remains two. `enq` appends at the back and `deq` removes from the front. Use `clear` to drop all entries. For a single fixed policy a built-in [array](array-methods.md) may already provide the operations you need.

## Undo the last arrival

```y,runnable
import std.collections;
let jobs = new collections.Deque<str>()
jobs.enq("send")
jobs.enq("save")
println(jobs.pop_back())
println(jobs.deq())
println(jobs.deq())
```

```output
save
send
none
```

Remove the newest arrival from the back. The remaining job still comes out of the front. No special marker string is needed to distinguish an empty queue from a job whose name is empty.

## Move a cursor, not a job

```y,runnable
import std.collections;
let jobs = new collections.Deque<str>()
jobs.enq("send")
jobs.enq("save")
let it = jobs.iter()
println(it.next())
println(it.next())
println(it.next())
println(jobs.len())
```

```output
send
save
none
2
```

The iterator ran out of jobs, but the queue still holds two. A new iterator would start from the beginning. This is what allows a `for` loop to inspect the queue without consuming it. Finish using the iterator before modifying the queue.

## Queue by numeric priority

```y,runnable
import std.collections;
let jobs = new collections.Queue()
jobs.push(20, 101)
jobs.push(10, 102)
if let some(entry) = jobs.pop() { println(entry.val) }
```

```output
102
```

This `Queue` is a **minimum-priority** queue of integer pairs. The job with key 10 wins, so the result is 102. Do not assume a particular order among equal keys.

## Pick your own priority

```y,runnable
import std.collections;
let heap = new collections.Heap<long>((a, b) => a > b)
heap.push(3)
heap.push(9)
println(heap.peek() ?? 0)
```

```output
9
```

The strict ordering puts the largest number first. `peek` leaves 9 in the heap. `pop` would remove it. Keep the ordering stable while items are stored; changing a captured sorting preference does not rearrange old entries.

## Retain the most recent samples

```y,runnable
import std.collections;
let history = new collections.Ring<long>(2)
history.push(1)
history.push(2)
println(history.push(3))
println(history.peek() ?? 0)
```

```output
false
2
```

The third push prints false. For a full ring of positive capacity that means **an old item was overwritten**, not that the new one was rejected. The oldest remaining sample is 2. A zero-capacity ring cannot retain an item.

## Inspect available space

```y,runnable
import std.collections;
let recent = new collections.Ring<str>(2)
println(recent.is_empty())
recent.push("first")
recent.push("second")
println(recent.is_full())
println(recent.cap())
```

```output
true
true
2
```

The capacity is a bound, not a count of vacant places. If losing an old item is unacceptable, handle the full case before the next push. For a queue with no fixed capacity, use the deque and choose between `pop_front` and `pop_back` explicitly.

## Traverse in key order

```y,runnable
import std.collections;
let scores = new collections.TreeMap<str, long>()
scores.set("Zoe", 8)
scores.set("Ada", 9)
for name, score in scores { println(name, " ", score) }
```

```output
Ada 9
Zoe 8
```

Ada comes first, unlike an insertion-ordered built-in map. `get` returns an option. Use `TreeSet<T>` for ordered membership without a payload. The current implementation stores sorted arrays, so inserting near the front can move many entries.

## Tell an insertion point from a match

```y,runnable
import std.collections;
let prices = new collections.TreeMap<str, long>()
prices.set("A", 15)
prices.set("C", 30)
println(prices.find_pos("B"))
println(prices.has("B"))
```

```output
1
false
```

The missing key belongs between A and C. An insertion point of one does not mean the requested entry exists. Use `has` for membership and `get` for an optional value. An insertion point can also equal the length.

## Visit each distinct item in order

```y,runnable
import std.collections;
let labels = new collections.TreeSet<str>()
labels.add("z")
labels.add("a")
labels.add("z")
for label in labels { println(label) }
```

```output
a
z
```

The duplicate does not create a third member. Traversal follows the key order rather than insertion order. An iterator has a position. The loop asks for an iterator with `iter()`, then repeatedly calls its `next()` method until it returns `none`. Do not change the underlying collection while using this position.

## Remove a member once

```y,runnable
import std.collections;
let labels = new collections.TreeSet<str>()
labels.add("draft")
println(labels.remove("draft"))
println(labels.remove("draft"))
```

```output
true
false
```

The first result says a member was actually removed. The second is false because the set already lacked that member. Both leave `draft` absent. For a map this same operation takes a key, not a key-value pair.

## Limit a cache

```y,runnable
import std.collections;
let cache = new collections.LruCache<str, long>(2)
cache.set("a", 1)
cache.set("b", 2)
println(cache.get("a") ?? 0)
cache.set("c", 3)
println(cache.has("b"))
```

```output
1
false
```

Reading `a` refreshes its recency. The next insertion evicts `b`. Cache misses are expected; the cache must not be the only owner of information you cannot reconstruct.

## Observe cache access order

```y,runnable
import std.collections;
let cache = new collections.LruCache<str, long>(2)
cache.set("a", 1)
cache.set("b", 2)
println(cache.index_of("a"))
cache.get("a")
println(cache.index_of("a"))
println(cache.index_of("missing"))
```

```output
0
1
-1
```

A successful `get` makes the entry recent. `has` and `index_of` only inspect the cache. `touch(i)` moves a valid position to the recent end. Do not reuse an index after a reordering operation or pass the missing position to `touch`.

## Refresh without fetching the value

```y,runnable
import std.collections;
let cache = new collections.LruCache<str, long>(2)
cache.set("a", 1)
cache.set("b", 2)
let pos = cache.index_of("a")
if pos >= 0 { cache.touch(pos) }
cache.set("c", 3)
println(cache.has("a"))
println(cache.has("b"))
```

```output
true
false
```

There was no room for a third entry. Moving `a` to the recent end made `b` the candidate for eviction. Prefer `get` when you need the value anyway.

## Remember a dense set of indices

```y,runnable
import std.collections;
let used = new collections.BitSet(64)
used.set(3)
used.set(3)
println(used.count())
```

```output
1
```

There is one set bit. `len` measures the bit capacity, not the number set. Use `clear` for one index and `toggle` to flip it. `and_with` and `or_with` combine bit sets in place.

## Flip a selection

```y,runnable
import std.collections;
let active = new collections.BitSet(8)
active.toggle(2)
println(active.has(2))
active.toggle(2)
println(active.has(2))
```

```output
true
false
```

`toggle` is suitable for switching a selection after a click. To ensure a bit is off, independent of its old state, use `active.clear(2)` instead. The length is still eight.

## Keep the common positions

```y,runnable
import std.collections;
let open = new collections.BitSet(8)
open.set(1)
open.set(2)
let staffed = new collections.BitSet(8)
staffed.set(2)
staffed.set(3)
open.and_with(staffed)
for i in open { println(i) }
```

```output
2
```

Position 2 is the only one both open and staffed. The operation changed `open`. It did not return a new set. Start over and change `and_with` to `or_with` to keep positions meeting **either** condition. Use matching capacities for the two sets.

## Track connected groups

```y,runnable
import std.collections;
let groups = new collections.DSU(4)
groups.union(0, 1)
groups.union(1, 2)
println(groups.same(0, 2))
println(groups.size(0))
```

```output
true
3
```

The disjoint-set structure starts with four separate groups. The two merges create a group of three. `find` returns a representative, not necessarily the first member inserted. Use `same` when only connectivity matters.

## Count distinct groups

```y,runnable
import std.collections;
let groups = new collections.DSU(4)
groups.union(0, 1)
groups.union(1, 0)
println(groups.sets())
println(groups.find(0) == groups.find(1))
```

```output
3
true
```

The second merge asked for a connection that already exists. It did not reduce the number of groups again. The two representatives agree **now**. A later merge can change the representative, so keep the original item numbers.

## Change the element type

```y,runnable
import std.collections;
let labels = ["A", "North"]
let widths = collections.map(labels, s => s.length)
println(widths)
```

```output
[1, 5]
```

Mapping has preserved the positions, but now each position holds a byte count. The input type comes from the array. The result type comes from the callback.

## Keep the element type

```y,runnable
import std.collections;
let labels = ["A", "North"]
println(collections.filter(labels, s => s.length > 1))
```

```output
[North]
```

Here the callback returns a Boolean. It decides which **original** elements to keep. The output can be shorter than the input; it does not become an array of Booleans.

## Fold with a different result type

```y,runnable
import std.collections;
let words = ["red", "blue"]
let bytes = collections.fold(words, 0, (n, word) => n + word.length)
println(bytes)
```

```output
7
```

The input items are strings but the running result is a long. The seed, zero, comes **before** the callback, unlike the array method `words.reduce(callback, 0)`. The module's `map` and `filter` are generic functions too. The built-in array methods are often shorter when chaining stages.

## Implement iteration for your own type

```y,runnable
type Countdown = { start: long }
type Cursor = { left: long }
def (c: Countdown) iter() -> Cursor { { left: c.start } }
def (it: Cursor) next() -> long? {
    if it.left <= 0 { return none }
    let n = it.left
    it.left -= 1
    some(n)
}
let launch: Countdown = { start: 3 }
for n in launch { println(n) }
```

```output
3
2
1
```

`iter` makes fresh traversal state. `next` returns one value or `none` to finish. A pair iterator returns `(K, V)?` for a two-name loop. A `len` method supplies `len(x)` and a `has` method supplies membership. Use the same conventions for your own collections as for the library types.

## Use a record as a heap item

[The generic queue example](../../examples/generic_queue.y) orders `Task` records by their priority field. Search for `Heap<Task>`, then find the point where the application converts the option from `pop` into its own result. The heap can report absence without knowing which error message this caller wants.
