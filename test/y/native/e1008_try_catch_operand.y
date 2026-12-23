// expect-error: 'try ... catch' needs a Result<T, E> or Error? operand, got long
let x = try 1 catch { _ => 0 };
