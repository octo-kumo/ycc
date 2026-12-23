// scratch: the harness runs this fixture in a scratch directory (relative paths)
import fs;
import io;
let value: long = 7;
println(byte_at("A", 0));
let values = [1, 2];
// false: println(<integer>) formats into a stack buffer, so it allocates
// nothing (t379 pins that); heap_used stays 0 until something really does.
println(heap_used() > 0);
println(ptr_addr(&value) != 0);
eprint("eprint");
eprintln("ln-called");
sleep(1);
println("awake");
// Scratch directory: the harness gives each run its own.
let path = "ytest_t73.bin";
let written = match fs.write(path, bytes("Y!"), 420) { { value: _ } => true, { error: _ } => false };
println(written);
let data = match fs.read_text(path) { { value: s } => some(s), { error: _ } => none };
println(unwrap(data));
fs.remove_file(path);
