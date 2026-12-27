# std.random — Generate repeatable data

Use a seeded stream when you want to reproduce a simulation or a failing test. The state changes on each draw. These values are deterministic, not secret.

## Reproduce a sequence

```y,runnable
import std.random;
let a = random.seeded(42)
let b = random.seeded(42)
println(a.next() == b.next())
```

```output
true
```

Two independent streams start at the same position. Assigning `let b = a` instead would alias one stream and consume two successive numbers. Record the seed and the input when reporting a failure.

## Choose an array position

```y,runnable
import std.random;
let r = random.seeded(0)
let words = ["north", "east", "south", "west"]
println(words[r.below(words.length)])
```

```output
north
```

`below(n)` excludes `n`. Always establish that the array is nonempty first. A bad bound can give zero; that does not make zero a valid index in an empty array.

## Roll a die

```y,runnable
import std.random;
let r = random.seeded(7)
println(r.range(1, 6))
```

```output
1
```

Unlike `below` or a loop range, both endpoints are included. Use `r.chance(25)` for a yes-or-no draw with a 25 percent chance, not `range(0, 100) < 25`, which has 101 possible outcomes.

## Replay one draw

```y,runnable
import std.random;
let r = random.seeded(12)
let checkpoint = r.state()
let first = r.next()
r.set_state(checkpoint)
println(first == r.next())
```

```output
true
```

The saved state is the position in this stream, not a fresh seed. Restoring it repeats the next draw. A different number of draws before the checkpoint would produce a different continuation.

## Test the edges of a probability

```y,runnable
import std.random;
let r = random.seeded(7)
let before = r.state()
println(r.chance(0))
println(r.chance(100))
println(before == r.state())
```

```output
false
true
true
```

The impossible and certain cases do not consume a draw. Change 100 to 99. The answer to the second call may still be true, but the stream has now advanced. That difference matters when replaying an experiment from a seed.

## Find the seed in an example

Compare [the guessing program](../../examples/play/guess.y) and [the grid simulation](../../examples/life/sim.y). Find the bound of a choice in the first and the probability of an event in the second. Save the input seed and replay the same calls in order when debugging a surprising result.
