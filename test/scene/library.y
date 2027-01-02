// Linux x64: exercise the standalone graphics loader both before and
// after the Y runtime starts parking threads around library calls. Only
// the owner thread may use the loader and its C argument buffers.
import std.syslib as dl;

assert dl.ready()
let tls = dl.sym("libc.so.6", "__errno_location")
let size = dl.sym("libc.so.6", "strlen")
assert tls && size
let base = dl.call0(tls)
assert base

def calls(n: long) -> long {
    let total = 0
    for i in 0..n {
        let text = "instance " + i as str
        let length = dl.call1(size, dl.cstr(text))
        assert length == text.length && dl.call0(tls) == base
        total += length
    }
    total
}

assert calls(1) == 10
let worker = spawn {
    let lengths = 0
    for i in 0..512 { lengths += ("instance " + i as str).length }
    lengths
}
let total = calls(512)
assert total == (join worker) && calls(512) == total
println("shared library TLS and Y thread state ok")
