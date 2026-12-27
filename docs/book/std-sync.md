# std.sync — Coordinate workers

Use a channel to transfer work, a wait group to count outstanding tasks and a synchronized map for individually protected lookups. For a shared invariant spanning several operations, use a [mutex](10-concurrency-and-pointers.md).

## Send one item

```y,native
import std.sync;
let messages = new sync.Chan<str>(1)
messages.send("ready")
println(messages.recv() ?? "closed")
messages.close()
```

```output
ready
```

A capacity of one allows this single send before a receive. A second send here would block because no other worker is available to empty the channel. The minimum capacity is one, not an unbuffered handoff.

## Wait for a producer to finish

```y,native
import std.sync;
let messages = new sync.Chan<long>(1)
let producer = spawn {
    messages.send(5)
    messages.send(8)
    messages.close()
}
while true {
    let some(n) = messages.recv() else { break }
    println(n)
}
join producer
```

```output
5
8
```

The consumer makes room for the second send. Closing prevents new sends, but already queued messages remain available. `recv` reports `none` only when closed and drained. A send to a closed channel returns false. Let the last producer close the channel and do not join a blocked sender before draining it.

## Drain a closed channel

What happens if the producer closes before the consumer starts? Test this in one thread, with room for the whole message.

```y,native
import std.sync;
let inbox = new sync.Chan<str>(1)
inbox.send("last item")
inbox.close()
println(inbox.send("too late"))
println(inbox.recv() ?? "empty")
println(inbox.recv() ?? "empty")
```

```output
false
last item
empty
```

The first receive still succeeds. Closure is a promise that no more items will arrive, not a request to throw away queued items. In the consumer loop above, replacing `recv` with a test for closure would risk losing the last item.

## Observe a channel

```y,native
import std.sync;
let inbox = new sync.Chan<long>(2)
inbox.send(7)
inbox.close()
println(inbox.is_closed())
println(inbox.len())
```

```output
true
1
```

The channel is closed but not empty. Neither query reserves an item for you. With other workers running, the state can change between the two calls. Let `recv` tell you whether **you** received an item.

## Wait for a group

```y,native
import std.sync;
let pending = new sync.WaitGroup()
pending.add(2)
let first = spawn { pending.done() }
let second = spawn { pending.done() }
pending.wait()
println("both reported")
join first
join second
```

```output
both reported
```

Register the count **before** starting workers. Match each unit with exactly one `done`. The group signals completion of counted work. It does not carry results or take ownership of the thread handles. In a longer worker, defer `done` to cover early returns.

## Protect individual operations

```y,native
import std.sync;
let scores = new sync.SyncMap<str, long>()
scores.set("Ada", 7)
println(scores.get("Ada") ?? 0)
println(scores.remove("Ada") ?? 0)
```

```output
7
7
```

Both calls yield 7. `remove` returns the former value or absence. A separate `get` followed by `set` does not make an atomic increment: another worker could write in between. Nor does protecting a map protect subsequent edits to an object obtained from it.

## Remove all entries

```y,native
import std.sync;
let index = new sync.SyncMap<str, long>()
index.set("A", 0)
println(index.has("A"))
index.clear()
println(index.len())
```

```output
true
0
```

A key mapped to zero is still present. After `clear` there are no keys. Here only one worker uses the map, so the observations are repeatable. In a shared map another worker could add an entry immediately after `clear` returns.
