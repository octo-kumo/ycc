// expect-error: 3:15: error: 'identity' arg 0: expected long, got str
def identity<T>(x: T) -> T { x };
identity<long>("incorrect");
