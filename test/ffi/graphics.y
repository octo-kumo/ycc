// Exercise the UI/GPU integer-call path without a window or a GPU.
// A dynamic process must use its existing loader and keep its native TLS.
import dl from "../../src/y/std/gpu/gpu_dl.y";
import std.ffi;

def run(path: str) -> Result<void, ffi.Error> {
    let lib = try ffi.open(path);
    let abs = dl.sym("libc.so.6", "abs");
    let sum = dl.sym(path, "sum_words");
    if !abs || !sum { exit(2) }
    let args: [long; 24] = [2; 24];
    println(dl.call1(abs, -42), ",", dl.call(sum, &args[0], 9));
    try lib.close();
}

if let { error: e } = run(argv()[1]) { eprintln(e); exit(1) }
