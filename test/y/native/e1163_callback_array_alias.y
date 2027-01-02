// expect-error: let 'tasks': expected [() -> void], got [() -> long]; an array is shared, so copy it with '[:]' to drop the results
// A function added through `tasks` would return nothing to a caller of `counts`.
let counts = [() => 1]
let tasks: [() -> void] = counts
