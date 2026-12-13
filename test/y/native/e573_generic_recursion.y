// expect-error: 2:24: error: generic specialization limit exceeded for 'Growing'
type Growing<T> = { x: Growing<[T]> };
let bad: Growing<long> = 0;
