// Use the checker's fixed signatures even in an incomplete expression.
// Overloaded calls and syntax forms have no single fixed checker entry.
import types from "../types.y";
import langschema from "../language_schema.y";

type BuiltinHelp = { signature: str, doc: str };

const builtin_docs: {str => str} = {
    "mmio": "Bind a mapped, naturally aligned address without touching it. Each integer field access is volatile, not atomic or a device fence. Native x64 only.",
    "range": "Return an array of integers from 0 to count - 1. range(3) gives [0, 1, 2].",
    "readline": "Read one line from stdin without its trailing LF. Return none at end of input.",
    "print": "Write values to stdout without separators or a trailing newline.",
    "println": "Write values to stdout followed by one newline. println() writes a blank line.",
    "eprint": "Write values to stderr without separators or a trailing newline.",
    "eprintln": "Write values to stderr followed by one newline. eprintln() writes a blank line.",
    "len": "Count elements in a collection or bytes in a string.",
    "sizeof": "Return the size in bytes of a type or value.",
    "offsetof": "Return the byte offset of a field in a packed or record type.",
    "syscall": "Invoke a raw OS system call with up to six integer arguments.",
    "os_call": "Call a named platform runtime primitive.",
    "ptr_addr": "Return the raw integer address of a pointer.",
    "ptr_from": "Reinterpret a raw integer address as a typed pointer.",
    "jmp_at": "Transfer control directly to a raw machine address.",
    "argv": "Return the program name followed by its command-line arguments.",
    "typeof": "Return the static type of a value as text.",
    "type": "Describe a type: its name, kind, fields and cases. The reflect module names the result.",
    "some": "Wrap a value in an option.",
    "is_some": "Test whether an option contains a value.",
    "unwrap": "Extract an option's value. Fails at runtime on none.",
    "bytes": "Copy the bytes of a string into an array.",
    "from_bytes": "Build a string from a byte array.",
    "split": "Split text at each delimiter.",
    "join": "Join formatted array elements with a separator. join also waits for a spawned task.",
    "push": "Return a new array with value appended at the end.",
    "prepend": "Return a new array with value inserted at the start.",
    "keys": "Copy map keys in insertion order.",
    "values": "Copy map values in insertion order.",
    "trim": "Remove surrounding whitespace.",
    "ord": "Return the first byte or -1 for an empty string.",
    "byte_at": "Return the byte at a zero-based index.",
    "chr": "Make a one-byte string.",
    "index_of": "Return the first byte index of sub in text from start, or -1.",
    "last_index_of": "Return the last byte index of sub in text up to start, or -1.",
    "mod": "Compute the floored remainder with the sign of the divisor.",
    "min": "Return the smaller of two ordered values.",
    "max": "Return the larger of two ordered values.",
    "abs": "Return the absolute value of a number.",
    "clamp": "Constrain value to the inclusive range [low, high].",
    "clock_us": "Read a monotonic clock in microseconds.",
    "time_us": "Read wall clock time in microseconds.",
    "sleep": "Pause for the given number of milliseconds.",
    "heap_used": "Return the number of bytes allocated on the heap.",
    "spawn": "Start a concurrent thread running a function or block and return its handle.",
    "fork": "Fork the current process. Returns 0 in the child and the child PID in the parent.",
    "wait_pid": "Wait for a forked child process to exit and return its exit status.",
    "mutex": "Create a new unlocked mutual exclusion lock.",
    "sem": "Create a counting semaphore with the given initial count.",
    "lock": "Acquire a mutex lock, blocking until it is available.",
    "try_lock": "Try to acquire a mutex without blocking. Returns true if acquired.",
    "post": "Increment a semaphore count and wake a waiting thread.",
    "wait": "Wait until a semaphore count is positive, then decrement it.",
    "wait_for": "Wait on a semaphore up to ms milliseconds. Returns true if acquired.",
    "exit": "Terminate the program with this exit code.",
    "self": "Refer to the enclosing function recursively.",
    "none": "Empty option literal.",
    "sqrtf": "Return the IEEE-754 single-precision square root of an f32 value.",
    "atomic_add": "Atomically add value to items[index] and return the previous element value.",
    "atomic_cas": "Atomically replace items[index] with desired when it equals expected; return the previous value.",
    "atomic_min": "Atomically store min(items[index], value) and return the previous element value.",
    "atomic_max": "Atomically store max(items[index], value) and return the previous element value.",
    "gpu_kernel": "Pair a WorkItem compute entry point with CPU, SPIR-V and WGSL implementations.",
    "gpu_raster": "Check a vertex and fragment function together and generate a raster program and vertex layout.",
    "gpu_surface": "Compile a checked material function (Vec3, Vec2, f32, Surface) -> Surface for scene.Shader.",
    "gpu_sky": "Compile a checked radiance function (Vec3, Vec3, Vec3, Vec3, f32) -> Vec3 for scene.Sky.",
    "gpu_cloud": "Compile a checked cloud field (Vec2, f32, f32) -> f32 for scene.Clouds.",
    "gpu_map_kernel": "Compile a 1-arg compute function to a GPU map kernel descriptor.",
    "gpu_filter_kernel": "Compile a 1-arg compute predicate to a GPU filter kernel descriptor.",
    "gpu_reduce_kernel": "Compile a 2-arg associative compute function to a GPU reduction kernel descriptor.",
};

def keyword_doc(word: str) -> str { langschema.KEYWORD_DOCS[word] ?? "" }

def builtin_help(name: str) -> BuiltinHelp {
    if name != "readline" && name != "type" && !is_intrinsic_name(name) { return { signature: "", doc: "" } }
    let spec = builtin_spec(name);
    let detail = "";
    if spec.valid {
        let params: [str] = [];
        for i in 0..len(spec.args) {
            let label = trim(spec.contexts[i][len(name):]);
            if label.starts_with("'s ") { label = label[3:] }
            if label == "" { label = "value" }
            let ty = spec.args[i];
            params += label + ": " + (ty.k == K.tnone ? "T" : types.tstr(ty))
        }
        detail = "(" + ", ".join(params) + ") -> " + types.tstr(spec.ret)
    } else if parser.output_name(name) { detail = "(values...) -> void" }
    else if name == "readline" { detail = "() -> str?" }
    else if name == "len" { detail = "(value: T) -> long" }
    else if name == "some" { detail = "(value: T) -> T?" }
    else if name == "is_some" { detail = "(value: T?) -> bool" }
    else if name == "unwrap" { detail = "(value: T?) -> T" }
    else if name == "from_bytes" { detail = "(data: [byte]) -> str" }
    else if name == "min" || name == "max" { detail = "(a: T, b: T) -> T" }
    else if name == "abs" { detail = "(value: T) -> T" }
    else if name == "clamp" { detail = "(value: T, low: T, high: T) -> T" }
    else if name == "keys" { detail = "(map: {K => V}) -> [K]" }
    else if name == "values" { detail = "(map: {K => V}) -> [V]" }
    else if name == "index_of" || name == "last_index_of" { detail = "(text: str, sub: str, start: long = …) -> long" }
    else if name == "join" { detail = "(items: [T], separator: str) -> str" }
    else if name == "push" || name == "prepend" { detail = "(items: [T], value: T) -> [T]" }
    else if name == "type" { detail = "(T) -> reflect.Type" }
    else if name == "mmio" { detail = "(T, base: long) -> MMIO[T]" }
    else if name == "sizeof" { detail = "(T) -> long" }
    else if name == "offsetof" { detail = "(T, field) -> long" }
    else if name == "ptr_addr" { detail = "(pointer: *T) -> long" }
    else if name == "ptr_from" { detail = "(address: long) -> *T" }
    else if name == "syscall" { detail = "(number: long, args...) -> long" }
    else if name == "os_call" { detail = "(name: str, args...) -> long" }
    else if name == "spawn" { detail = "(fn: () -> T) -> long" }
    else if name == "fork" { detail = "() -> long" }
    else if name == "wait_pid" { detail = "(pid: long) -> long" }
    else if name == "mutex" { detail = "() -> mutex" }
    else if name == "sem" { detail = "(count: long) -> sem" }
    else if name == "lock" { detail = "(m: mutex) -> void" }
    else if name == "try_lock" { detail = "(m: mutex) -> bool" }
    else if name == "post" { detail = "(s: sem) -> void" }
    else if name == "wait" { detail = "(s: sem) -> void" }
    else if name == "wait_for" { detail = "(s: sem, ms: long) -> bool" }
    else if name == "jmp_at" { detail = "(address: long) -> void" }
    else if name == "sqrtf" { detail = "(x: f32) -> f32" }
    else if name == "atomic_add" || name == "atomic_min" || name == "atomic_max" { detail = "(items: [T], index: long, value: T) -> T" }
    else if name == "atomic_cas" { detail = "(items: [T], index: long, expected: T, desired: T) -> T" }
    else if name == "gpu_kernel" { detail = "(fn, lx?: long, ly?: long, lz?: long) -> gpu.Program" }
    else if name == "gpu_raster" { detail = "(vertex, fragment) -> gfx.Program" }
    else if name == "gpu_surface" { detail = "(shade[, \"compact\"]) -> str" }
    else if name == "gpu_sky" { detail = "(sky[, \"compact\"]) -> str" }
    else if name == "gpu_cloud" { detail = "(cover[, \"compact\"]) -> str" }
    else if name == "gpu_map_kernel" || name == "gpu_filter_kernel" || name == "gpu_reduce_kernel" { detail = "(fn) -> gpu.Program" }
    let doc = builtin_docs[name] ?? "";
    { signature: detail == "" ? "" : name + detail, doc: doc }
}

export { builtin_help, keyword_doc, BuiltinHelp };
