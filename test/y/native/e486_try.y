// expect-error: 'try' needs an enclosing function returning Result<T, E>
// expect-error: 'try' needs a Result<T, E> operand; handle options with if let or match, got long
// expect-error: 'try' cannot propagate str as long
def fetch() -> Result<long, str> { { error: "bad" } }
try fetch();
def incompatible() -> Result<long, long> { { value: try fetch() } }
def wrong() -> Result<long, str> { try 1; fetch() }
