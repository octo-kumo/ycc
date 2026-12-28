// expect-error: 'try ... catch' needs a Result<T, E> operand; handle options with if let or match, got long
let x = try 1 catch { _ => 0 };
