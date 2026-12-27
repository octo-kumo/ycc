# Threads and Coordination

When the caller can wait for one result, return it from a worker. Share mutable state only when the workers really need it. These examples run with the default collector settings.

## Collect a result

```y,runnable
let answer = spawn { 6 * 7 }
println(join answer)
```

```output
42
```

`spawn` starts the work and returns a handle. `join` waits and yields 42. The handle behaves like a function of no arguments. Calling it again retrieves the result, not a second execution. Join every worker whose work must finish before the program exits.

## Start before waiting

```y,runnable
let left = spawn { 10 + 20 }
let right = spawn { 30 + 40 }
let a = join left
let b = join right
println(a + b)
```

```output
100
```

Both tasks can make progress before the first wait. Joining the first immediately after starting it would serialize the work. These additions are too small to benefit from threads; the point is that the answer does not depend on scheduling.

## Protect shared state

```y,runnable
let guard = mutex()
let counts = [0]
let worker = spawn {
    lock guard { counts[0] += 1; }
}
lock guard { counts[0] += 1; }
join worker
println(counts[0])
```

```output
2
```

The array is shared. An increment reads and writes; without coordination both workers could read the same old value. The mutex allows only one protected block at a time. The last read is after the join. While workers are active, protect reads with the same mutex too.

`try_lock guard { ... }` returns false without running its block if the mutex is busy. Keep locked sections short. Do not wait for a worker that needs a lock you are holding.

## Try without waiting

```y,runnable
let guard = mutex()
let updates = [0]
let ran = try_lock guard { updates[0] += 1; }
println(ran)
println(updates[0])
```

```output
true
1
```

With no other worker the result is `true` and the count becomes 1. Under contention, a `false` result means the **whole block was skipped**. That is useful when a preview can wait until the next frame. It is wrong for an update you cannot afford to lose.

## Signal readiness

```y,runnable
let ready = sem(0)
let worker = spawn {
    post ready
    42
}
wait ready
println(join worker)
```

```output
42
```

A semaphore stores permits. It starts here with none. `post` adds one and `wait` consumes one, even if the post happened before the wait. A permit announces a point in the work, not necessarily completion. `join` still has a job.

## Bound the wait

```y,runnable
let ready = sem(1)
println(wait_for(ready, 10))
println(wait_for(ready, 10))
```

```output
true
false
```

The first timed wait consumes the permit. With no producer, the next times out and returns false. Timeouts are in milliseconds.

## Update one integer atomically

```y,runnable
let tickets = [7]
let previous = atomic_add(tickets, 0, 1)
println(previous)
println(tickets[0])
```

```output
7
8
```

The operation returns 7 and stores 8 in a single atomic update. `atomic_min`, `atomic_max` and `atomic_cas` also return the previous element. Compare-and-swap stores the desired value only if the previous value equals the expected one.

Use mutable arrays of `i32`, `u32`, `long` or `u64`. Keep the storage stable while workers use it. An atomic update of one slot is not a transaction on the rest of the array. For an invariant involving several fields, use a lock.

## Claim an unused slot

```y,runnable
let owner = [0]
println(atomic_cas(owner, 0, 0, 12))
println(atomic_cas(owner, 0, 0, 25))
println(owner[0])
```

```output
0
12
12
```

Both calls ask to replace 0. The first finds 0, returns it and installs 12. The second finds 12, returns it and leaves the slot alone. A caller can tell whether it won by comparing the **returned** value with its expected value, not by doing another read after the update.

## Choose a communication pattern

- Send values between workers with the bounded channel in [std.sync](std-sync.md). Decide who closes it before starting the workers.
- Split a large index space into chunks with [std.par](std-par.md). Prefer disjoint output ranges.
- Run another executable through [std.process](std-process.md). It does not share ordinary Y bindings.

## Fork a process

The following example is for a local Linux run. It creates a child process, not a thread.

```y,native
let pid = fork { exit(3) }
if pid < 0 {
    eprintln("could not fork")
} else {
    println(wait_pid(pid))
}
```

The parent waits using the child identifier. A normal exit yields the exit status, here 3. A child that reaches the end of the block exits with zero. A failed fork is not a child to wait for. Do not use this as a replacement for `spawn` when your goal is to share results in memory.
