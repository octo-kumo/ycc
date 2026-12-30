// Shared compiler/editor vocabulary. Contextual words remain identifier tokens.
const RESERVED_WORDS = ["let", "const", "def", "ndef", "if", "else", "while", "for", "foreach", "in", "return", "true", "false", "break", "continue", "defer", "try"];
const CONTEXTUAL_WORDS = ["match", "type", "distinct", "enum", "readonly", "deterministic", "noalloc", "pure", "compute", "total", "spawn", "fork", "lock", "try_lock", "join", "post", "wait", "mutex", "sem", "self", "none", "import", "export", "cabi", "embed", "from", "region", "heap", "packed", "bits", "as", "to", "is", "convert", "new", "catch", "fail"];
const PROMISE_WORDS = ["deterministic", "noalloc", "pure", "compute", "total"];

type StringMethodSpec = { names: str, fn: str, params: [str], required: long, result: str, default: str, last: bool };
const STRING_METHODS: [StringMethodSpec] = [
    { names: "split", fn: "split", params: ["str"], required: 1, result: "[str]", default: "", last: false },
    { names: "join", fn: "join", params: ["[T]"], required: 1, result: "str", default: "", last: true },
    { names: "trim strip", fn: "trim", params: [], required: 0, result: "str", default: "", last: false },
    { names: "trim_start lstrip", fn: "y_str_trim_start", params: [], required: 0, result: "str", default: "", last: false },
    { names: "trim_end rstrip", fn: "y_str_trim_end", params: [], required: 0, result: "str", default: "", last: false },
    { names: "pad_left", fn: "y_str_pad_left", params: ["long", "str"], required: 1, result: "str", default: " ", last: false },
    { names: "pad_right", fn: "y_str_pad_right", params: ["long", "str"], required: 1, result: "str", default: " ", last: false },
    { names: "center", fn: "y_str_center", params: ["long", "str"], required: 1, result: "str", default: " ", last: false },
    { names: "starts_with", fn: "y_str_starts_with", params: ["str"], required: 1, result: "bool", default: "", last: false },
    { names: "ends_with", fn: "y_str_ends_with", params: ["str"], required: 1, result: "bool", default: "", last: false },
    { names: "contains", fn: "y_str_contains", params: ["str"], required: 1, result: "bool", default: "", last: false },
    { names: "index_of", fn: "index_of", params: ["str", "long"], required: 1, result: "long", default: "0", last: false },
    { names: "last_index_of", fn: "last_index_of", params: ["str", "long"], required: 1, result: "long", default: "9223372036854775807", last: false },
    { names: "count", fn: "y_str_count", params: ["str"], required: 1, result: "long", default: "", last: false },
    { names: "replace", fn: "y_str_replace", params: ["str", "str"], required: 2, result: "str", default: "", last: false },
    { names: "upper", fn: "y_str_upper", params: [], required: 0, result: "str", default: "", last: false },
    { names: "lower", fn: "y_str_lower", params: [], required: 0, result: "str", default: "", last: false },
    { names: "repeat", fn: "y_str_repeat", params: ["long"], required: 1, result: "str", default: "", last: false },
    { names: "lines", fn: "y_str_lines", params: [], required: 0, result: "[str]", default: "", last: false },
    { names: "bytes", fn: "bytes", params: [], required: 0, result: "[byte]", default: "", last: false },
    { names: "ord", fn: "ord", params: [], required: 0, result: "long", default: "", last: false },
    { names: "byte_at", fn: "byte_at", params: ["long"], required: 1, result: "long", default: "", last: false },
];
const INTRINSICS: [str] = ["print", "println", "eprint", "eprintln", "syscall", "len", "sizeof", "offsetof", "mmio", "push", "some", "is_some", "unwrap",
    "opt$test", "opt$val", "region$", "region$auto", "heap$", "str$hold", "str$keep", "str$dup", "str$app", "str$appb", "str$free", "values",
    "map$keys", "map$vals", "map$boxes", "map$zidx", "map$dead", "map$live", "map$setlive", "map$find", "map$note", "map$del", "map$reindex",
    "set$keys", "set$zidx", "set$dead", "set$live", "set$setlive", "set$find", "set$note", "set$del", "set$reindex",
    "trim", "ord", "byte_at", "chr", "index_of",
    "mod", "min", "max", "abs", "clamp",
    "prepend",
    "last_index_of", "join", "split", "clock_us",
    "time_us", "sleep", "heap_used", "keys", "spawn", "fork", "wait_pid",
    "mutex", "sem", "lock", "try_lock", "post", "wait", "wait_for", "exit", "argv", "range", "typeof", "bytes",
    "from_bytes", "ptr_addr", "ptr_from", "os_call", "ffi$bind", "ffi$callback", "jmp_at", "self", "none", "#fmt", "#put", "#type_of",
    "atomic_add", "atomic_cas", "atomic_min", "atomic_max", "sqrtf",
    "gpu_kernel", "gpu_map_kernel", "gpu_filter_kernel", "gpu_reduce_kernel"];

export { INTRINSICS, RESERVED_WORDS, CONTEXTUAL_WORDS, PROMISE_WORDS, STRING_METHODS, StringMethodSpec };
