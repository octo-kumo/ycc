// Use the checker's fixed signatures even in an incomplete expression.
// Overloaded calls and syntax forms have no single fixed checker entry.
import types from "../types.y";

type BuiltinHelp = { signature: str, doc: str };

const builtin_docs: {str => str} = {
    "range": "Return an array of integers from 0 to count - 1. range(3) gives [0, 1, 2].",
    "readline": "Read one line from stdin without its trailing LF. Return none at end of input.",
    "print": "Write values to stdout without separators or a trailing newline.",
    "println": "Write values to stdout followed by one newline. println() writes a blank line.",
    "eprint": "Write values to stderr without separators or a trailing newline.",
    "eprintln": "Write values to stderr followed by one newline. eprintln() writes a blank line.",
    "len": "Count elements in a collection or bytes in a string.",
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
    "keys": "Copy map keys in insertion order.",
    "values": "Copy map values in insertion order.",
    "trim": "Remove surrounding whitespace.",
    "ord": "Return the first byte or -1 for an empty string.",
    "byte_at": "Return the byte at a zero-based index.",
    "chr": "Make a one-byte string.",
    "mod": "Compute the floored remainder with the sign of the divisor.",
    "clock_us": "Read a monotonic clock in microseconds.",
    "time_us": "Read wall clock time in microseconds.",
    "sleep": "Pause for the given number of milliseconds.",
    "heap_used": "Return the number of bytes allocated on the heap.",
    "exit": "Terminate the program with this exit code.",
    "sqrtf": "Return the IEEE-754 single-precision square root of an f32 value.",
    "atomic_add": "Atomically add value to items[index] and return the previous element value.",
    "atomic_cas": "Atomically replace items[index] with desired when it equals expected; return the previous value.",
    "atomic_min": "Atomically store min(items[index], value) and return the previous element value.",
    "atomic_max": "Atomically store max(items[index], value) and return the previous element value.",
    "gpu_kernel": "Compile a compute function to a GPU SPIR-V/WGSL kernel descriptor.",
    "gpu_map_kernel": "Compile a 1-arg compute function to a GPU map kernel descriptor.",
    "gpu_filter_kernel": "Compile a 1-arg compute predicate to a GPU filter kernel descriptor.",
    "gpu_reduce_kernel": "Compile a 2-arg associative compute function to a GPU reduction kernel descriptor.",
    "gpu_global_id": "Return the X component of the current GPU thread's global invocation ID.",
    "gpu_global_id_y": "Return the Y component of the current GPU thread's global invocation ID.",
    "gpu_global_id_z": "Return the Z component of the current GPU thread's global invocation ID.",
    "gpu_local_id": "Return the X component of the current GPU thread's workgroup-local ID.",
    "gpu_local_id_y": "Return the Y component of the current GPU thread's workgroup-local ID.",
    "gpu_group_id": "Return the X component of the current GPU workgroup ID.",
    "gpu_group_id_y": "Return the Y component of the current GPU workgroup ID.",
    "gpu_group_size": "Return the X dimension of the current GPU workgroup size.",
    "gpu_barrier": "Synchronize all threads and workgroup shared memory within the current GPU workgroup.",
    "gpu_shared_f32": "Declare a fixed-size f32 workgroup-shared array inside a GPU compute kernel.",
    "gpu_shared_i32": "Declare a fixed-size i32 workgroup-shared array inside a GPU compute kernel.",
    "gpu_shared_u32": "Declare a fixed-size u32 workgroup-shared array inside a GPU compute kernel."
};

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
    else if name == "sizeof" { detail = "(T) -> long" }
    else if name == "offsetof" { detail = "(T, field) -> long" }
    else if name == "ptr_addr" { detail = "(pointer: *T) -> long" }
    else if name == "ptr_from" { detail = "(address: long) -> *T" }
    else if name == "syscall" { detail = "(number: long, args...) -> long" }
    else if name == "os_call" { detail = "(name: str, args...) -> long" }
    else if name == "sqrtf" { detail = "(x: f32) -> f32" }
    else if name == "atomic_add" || name == "atomic_min" || name == "atomic_max" { detail = "(items: [T], index: long, value: T) -> T" }
    else if name == "atomic_cas" { detail = "(items: [T], index: long, expected: T, desired: T) -> T" }
    else if name == "gpu_kernel" { detail = "(fn, lx?: long, ly?: long, lz?: long) -> str" }
    else if name == "gpu_map_kernel" || name == "gpu_filter_kernel" || name == "gpu_reduce_kernel" { detail = "(fn) -> str" }
    else if name in ["gpu_global_id", "gpu_global_id_y", "gpu_global_id_z", "gpu_local_id", "gpu_local_id_y", "gpu_group_id", "gpu_group_id_y", "gpu_group_size"] { detail = "() -> long" }
    else if name == "gpu_barrier" { detail = "() -> void" }
    else if name == "gpu_shared_f32" { detail = "(count: long) -> [f32]" }
    else if name == "gpu_shared_i32" { detail = "(count: long) -> [i32]" }
    else if name == "gpu_shared_u32" { detail = "(count: long) -> [u32]" }
    let doc = builtin_docs[name] ?? "";
    { signature: detail == "" ? "" : name + detail, doc: doc }
}

export { builtin_help, BuiltinHelp };
