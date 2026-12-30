/** Bind an exact, non-variadic C function signature. Supplying the wrong
    type is unsafe. Calling the function after Library.close traps. */
def bind<F>(symbol: ffi.Symbol) -> F {
    ffi_bind(F, symbol.address, symbol.owner.state)
}

/** Root a Y closure and give it a C entry point. There are 32 simultaneous
    slots per distinct ABI signature, with no executable memory allocation. */
def callback<F>(fn: F) -> Result<ffi.Callback, ffi.Error> {
    let raw = ffi_callback(F, fn);
    if !raw {
        fail { operation: "callback", name: "", code: 0, message: "no free callback slots" }
    }
    let slot: *long = ptr_from(raw);
    { slot: raw, token: *(slot + 3) }
}

/** Keep Y values alive behind opaque nonzero integers. IDs are local to
    one table. Removing a handle never makes that ID valid again. */
type Handles<T> = { next: long, values: { long => T } };

def new Handles<T>() { { next: 1, values: {} } }

def (table: Handles<T>) add(value: T) -> long {
    let id = table.next;
    table.next = id + 1;
    table.values[id] = value;
    id
}

def (table: Handles<T>) get(id: long) -> T? { table.values[id] }

def (table: Handles<T>) remove(id: long) -> bool { table.values.remove(id) != none }
