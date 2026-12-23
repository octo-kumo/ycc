// expect-error: 'try' needs an enclosing function with a declared Result<T, E> or Error? return type
// expect-error: 'try' needs a Result<T, E> or Error? operand, got long
// expect-error: 'try' cannot propagate str as long
def fetch() -> Result<long, str> { { error: "bad" } }
try fetch();
def incompatible() -> Result<long, long> { { value: try fetch() } }
def wrong() -> Result<long, str> { try 1; fetch() }
