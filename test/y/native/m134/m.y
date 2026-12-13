// Module for t134_import_namespace.y: replaces a std def, and has a
// global named like one of the program's.
export { eof_state, get, lf };

let count = 1;
def y_stdin_sync() -> long { 7 };
def eof_state() -> long { y_stdin_sync() };
def get() -> long { count };
def lf(x: long) -> long { x + 1 };
