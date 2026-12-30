// Force an outbound call during initialization. Other callers must not
// observe 'ready' before the first call finishes the initializer.
import std.ffi;

type Abs = (i32) -> i32;
type Sleep = (u32) -> i32;

def init() -> Result<long, ffi.Error> {
    let lib = try ffi.open("libc.so.6");
    defer lib.close();
    let delay = ffi.bind<Sleep>(try lib.symbol("usleep"));
    let abs = ffi.bind<Abs>(try lib.symbol("abs"));
    delay(20000);
    abs(-42) as long
}

let ready = match init() { { value } => value, _ => -1 };
let calls = 0;

cabi "initialized" def first() -> long {
    if ready != 42 { return -1 }
    calls++;
    calls
}
