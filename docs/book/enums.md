# Enums and Cases

A shipment can be pending or delivered. Both cases might carry the same fields. Unlike a union of shapes, an enum distinguishes cases by their names. When you add a new one, the compiler can identify code that no longer covers every possibility.

## Name a closed set of choices

```y,runnable
enum Direction { North, East, South, West }
let turn = Direction.East
println(turn.name())
```

```output
East
```

An enum names cases, so two choices need not have different shapes. Here the cases have no fields. They can be compared and used as map keys. `Direction.names` lists spellings, and `Direction.cases` lists values when no case requires data.

## Visit every case

```y,runnable
enum Level { Low, High }
for level in Level.cases {
    println(level.name())
}
```

```output
Low
High
```

The loop prints `Low` and `High` in declaration order. It is useful for building a menu. Unlike a second hard-coded array of labels, it cannot forget a newly added case.

## Use a case as a key

```y,runnable
enum Level { Low, High }
let labels: {Level => str} = {}
labels[Level.Low] = "quiet"
println(labels[Level.Low] ?? "?")
```

```output
quiet
```

The type of the key rules out misspelled strings in the program. It does not require the map to contain an entry for every case. Try looking up `Level.High` and observe the fallback.

## Parse a case

```y,runnable
enum Level { Low, High }
let level = "High" to Level
println(level == some(Level.High))
```

```output
true
```

Try a spelling that is not in the declaration. The checked conversion produces `none`. The program does not have to invent a numeric code for an invalid level.

## Carry data on one case

```y,runnable
enum Event { Start, Stop { reason: str } }
let event = Event.Stop { reason: "finished" }
match event {
    Start => println("starting"),
    Stop { reason } => println(reason)
}
```

```output
finished
```

The constructor names the enum. Inside the match the expected type supplies that name. `reason` exists only in the `Stop` arm. Use an enum instead of a loose pair of a tag and an optional reason to prevent inconsistent combinations.

## Share data across cases

```y,runnable
enum Event(id: long, source: str = "app") {
    Open,
    Close { reason: str }
}
let opened = Event.Open { id: 7 }
println(opened.source)
```

```output
app
```

The fields in parentheses belong to every case. `id` is required, while `source` gets a literal default. Both can be read directly on an event. An extra `reason` remains specific to `Close`.

## Test just one case

```y,runnable
enum Event(id: long) { Start, Finish { seconds: long } }
let event = Event.Finish { id: 3, seconds: 7 }
if event is Finish {
    println(event.seconds)
}
```

```output
7
```

Inside the block you know why the `seconds` field is available. Outside, only the shared `id` is guaranteed. Use [patterns](patterns.md) if you need to consider several cases or look inside a field while choosing an arm.
