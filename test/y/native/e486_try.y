// expect-error: 'try' needs an enclosing function with a declared Result<T, E> return type
// expect-error: 'try' needs a Result<T, E> operand, got long
// expect-error: 'try' cannot propagate { error: str } as { error: long }
def fetch() -> Result<long, str> { { error: "bad" } }
try fetch();
def incompatible() -> Result<long, long> { { value: try fetch() } }
def wrong() -> Result<long, str> { try 1; fetch() }
