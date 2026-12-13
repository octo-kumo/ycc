// expect-error: 2:14: error: duplicate type parameter 'T'
type Pair<T, T> = { left: T, right: T };
