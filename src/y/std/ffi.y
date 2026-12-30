// Explicit, unsafe native interop. Importing the module alone does not
// enable the OS loader; only a reachable call does. See ffi.generic.y for
// bind<F>, callback<F> and Handles<T>.
import struct;

export { Error, Library, Symbol, Callback, open, symbol, address, close };

type Error = { operation: str, name: str, code: long, message: str };

// All aliases (including bound functions) share this cell. The first two
// words are part of the private bridge contract. Zero handle = closed.
type LibraryState = packed { handle: long, active: long };
type Library = { state: LibraryState };
type Symbol = { owner: Library, address: long };
type Callback = { slot: long, token: long };

def problem(operation: str, name: str, message: str) -> Error {
    { operation, name, code: 0, message }
}

// The OS primitive has already sampled GetLastError or dlerror on the
// calling thread. Copy libdl's borrowed diagnostic before the next call.
def loader_error(operation: str, name: str, status: long) -> Error {
    if status < 0 {
        let msg: *byte = ptr_from(-status);
        let buf: [byte] = [];
        while len(buf) < 4096 && *(msg + len(buf)) != 0 { buf += *(msg + len(buf)) }
        return problem(operation, name, from_bytes(buf))
    }
    let message = status > 0 ? "Windows loader error " + status as str : "loader returned a null address";
    { operation, name, code: status, message }
}

/** Load trusted native code in this process. Prefer an absolute path.
    The caller must close the library after its last use. */
def open(path: str) -> Result<Library, Error> {
    if path == "" || path.contains("\x00") { fail problem("open", path, "invalid library path") }
    let name = struct.cstr(path);
    let status = [0];
    let handle = os_call("y_os_ffi_open", &name[0], len(name), &status[0]);
    if !handle { fail loader_error("open", path, status[0]) }
    let state: LibraryState = { handle, active: 0 };
    { state: state }
}

/** Look up an exact, case-sensitive symbol. The loader cannot verify the
    type supplied later to ffi.bind. */
def (lib: Library) symbol(name: str) -> Result<Symbol, Error> {
    let state = lib.state;
    if !state.handle || state.active < 0 { fail problem("symbol", name, "library is closed") }
    if name == "" || name.contains("\x00") { fail problem("symbol", name, "invalid symbol name") }
    let text = struct.cstr(name);
    let status = [0];
    state.active = state.active + 1;
    let address = os_call("y_os_ffi_symbol", state.handle, &text[0], &status[0]);
    state.active = state.active - 1;
    if !address { fail loader_error("symbol", name, status[0]) }
    { owner: lib, address }
}

/** Invalidate all symbols and functions from this open. Fails while a
    call is active. Stop any native workers before closing their image. */
def (lib: Library) close() -> Result<void, Error> {
    let state = lib.state;
    if !state.handle { fail problem("close", "", "library is closed") }
    if state.active != 0 { fail problem("close", "", "library is busy") }
    let status = [0];
    state.active = -1;
    let ok = os_call("y_os_ffi_close", state.handle, &status[0]);
    state.active = 0;
    if !ok { fail loader_error("close", "", status[0]) }
    state.handle = 0;
}

// Slot: rooted closure, number of invocations, executable stub, generation.
// A copied ticket must never release a later user of the same slot.
def valid(cb: Callback) -> bool {
    if !cb.slot { return false }
    let slot: *long = ptr_from(cb.slot);
    *slot != 0 && *(slot + 3) == cb.token
}

/** The native function pointer, or null after close. */
def (cb: Callback) address() -> *byte {
    if !valid(cb) { return ptr_from(0) }
    let slot: *long = ptr_from(cb.slot);
    ptr_from(*(slot + 2))
}

/** Release the callback root. Unregister it with C and wait for any
    native callers first. Never call a saved pointer after close. */
def (cb: Callback) close() -> Result<void, Error> {
    if !valid(cb) { fail problem("close", "", "callback is closed") }
    let slot: *long = ptr_from(cb.slot);
    if *(slot + 1) != 0 { fail problem("close", "", "callback is busy") };
    *slot = 0;
    cb.slot = 0;
}
