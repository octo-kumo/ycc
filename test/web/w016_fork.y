// fork, pipe and wait4 in the page's host: a child has a copy of the memory
// and shares the descriptors, and its trap does not end the parent.
import std.fs;
import std.io;

let ends: [byte; 8] = [0; 8];
let shared = [1, 2, 3];
let reader = 0;
let writer = 0;
def open_pipe() -> long {
    let r = os_call("y_os_pipe", 0, &ends[0]);
    reader = ends[0] | (ends[1] << 8);
    writer = ends[4] | (ends[5] << 8);
    r
}
println("pipe ", open_pipe())
for i in 0..2 {
    if os_call("y_os_fork") == 0 {
        shared[0] = 100 + i;
        for j in 0..200000 { shared[1] += j }
        fs.write_all(fs.from_fd(writer), bytes(f"child {i}: {shared[0]} {shared[1]}\n"));
        exit(7 + i)
    }
}
fs.close(fs.from_fd(writer));
match fs.read_all(fs.from_fd(reader)) {
    Ok < [byte] > v => { let lines = from_bytes(v.value).split("\n"); println(len(lines), " lines, ", len(v.value), " bytes") },
    Err < io.Error > _ => println("read failed")
}
let status: [byte; 8] = [0; 8];
let codes = 0;
for _ in 0..2 { os_call("y_os_wait4", -1, &status[0]); codes += status[1] }
println("codes ", codes, ", mine ", shared[0], " ", shared[1])
let bad = os_call("y_os_fork");
if bad == 0 { let none_here: [long] = []; println(none_here[5]) }
println("collected ", os_call("y_os_wait4", bad, &status[0]) == bad, " ", status[0] | (status[1] << 8))
println("no child ", os_call("y_os_wait4", -1, &status[0]))
// each child forks once more: the nested copy sees its parent's change
open_pipe();
let k = os_call("y_os_fork");
if k == 0 {
    shared[2] = 40;
    let g = os_call("y_os_fork");
    if g == 0 { exit(shared[2] + 2) }
    exit(wait_pid(g))
}
println("grandchild ", wait_pid(k), " ", shared[2])
// no process is left holding the pipe's write end
for i in 0..40 { let c = os_call("y_os_fork"); if c == 0 { exit(i) }; if wait_pid(c) != i { println("wrong status") } }
fs.close(fs.from_fd(writer));
println("eof ", os_call("y_os_read", reader, &status[0], 8))
