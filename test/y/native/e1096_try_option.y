// expect-error: 'try' needs a Result<T, E> operand; handle options with if let or match
// expect-error: 'try ... catch' needs a Result<T, E> operand; handle options with if let or match
type E = { code: long }
def old() -> E? { none }
def save() -> Result<void, E> { try old(); }
try old() catch e => println(e.code)
