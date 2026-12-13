// expect-error: 3:8: error: generic 'Pair' expects 2 type arguments, got 1
type Pair<A, B> = { left: A, right: B };
let p: Pair<long> = { left: 1, right: 2 };
