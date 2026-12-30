import std.ffi;

type Callback = (long) -> long;
type Invoke = (*byte) -> long;
type Once = (*byte, long) -> long;
type Buffered = () -> void;
type Add = (long, long) -> long;
type Mixed = packed { tag: i8, value: float };
type Quad = packed { a: float, b: float, c: float, d: float };
type Words = packed { low: i64, high: i64 };
type Spill = (long, long, long, long, long, Words, Mixed, long) -> long;
type Transform = (Mixed, Quad) -> Quad;
type Call = (*byte, Mixed, Quad) -> Quad;

def register(add: Add, counts: [long]) -> Result<ffi.Callback, ffi.Error> {
    let captured = "value:" + len(counts) as str;
    ffi.callback<Callback>((x: long) => {
        // Allocate and call out again. The original caller and the other
        // workers can all be parked on different stacks during collection.
        let data: [byte] = [0; 131072];
        data[0] = len(captured) as byte;
        counts[0] += 1;
        add(x, data[0] as long)
    })
}

def run(path: str) -> Result<void, ffi.Error> {
    let lib = try ffi.open(path);
    if len(argv()) > 2 && argv()[2] == "exit" {
        let print_line = ffi.bind<Buffered>(try lib.symbol("buffered"));
        print_line();
        exit(17)
    }
    let invoke = ffi.bind<Invoke>(try lib.symbol("invoke"));
    let once = ffi.bind<Once>(try lib.symbol("once"));
    let transform = ffi.bind<Call>(try lib.symbol("transform"));
    let spill = ffi.bind<Spill>(try lib.symbol("spill"));
    let add = ffi.bind<Add>(try lib.symbol("plus"));
    let counts = [0];
    let cb = try register(add, counts);
    let saved = "parked:" + path;
    println(invoke(cb.address()), ",", counts[0], ",", saved == "parked:" + path);
    let stale: ffi.Callback = {...cb };
    try cb.close();
    let slots: [ffi.Callback] = [];
    for i in 0..32 {
        let delta = i;
        slots += try ffi.callback<Callback>((x: long) => x + delta)
    }
    println(once(slots[31].address(), 11), ",", ptr_addr(stale.address()) == 0);
    if let { error: e } = stale.close() { println(e.message) }
    if let { error: e } = register(add, counts) { println(e.message) }
    for slot in slots { try slot.close(); }
    let again = try register(add, counts);
    try again.close();
    let self_ticket: [ffi.Callback] = [];
    let busy = try ffi.callback<Callback>((x: long) => {
        if let { error: e } = self_ticket[0].close() {
            if e.message == "callback is busy" { return x }
        }
        0
    });
    self_ticket += busy;
    println(once(busy.address(), 19));
    try busy.close();
    let update = try ffi.callback<Transform>((m: Mixed, q: Quad) => {
        q.a = m.tag as float;
        q.b = m.value;
        q
    });
    let m: Mixed = { tag: -4, value: 12.5 };
    let pair: Words = { low: 6, high: 7 };
    println(spill(1, 2, 3, 4, 5, pair, m, 23));
    let q: Quad = { a: 1.0, b: 2.0, c: 3.0, d: 4.0 };
    let out = transform(update.address(), m, q);
    println(out.a, ",", out.b, ",", out.c, ",", out.d, ",", q.a);
    try update.close();
    try lib.close();
    if len(argv()) > 2 { println(add(20, 22)) }
}

match run(argv()[1]) {
    { error: e } => { eprintln(e); exit(1) },
    _ => {}
}
