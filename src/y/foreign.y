// Native image policy. A shared object is an output kind, not a new OS.
// Keep the public name, the private Y label and the C entry distinct. Only
// the latter is resolved by the assembler, independently of debug symbols.
type CExport = { name: str, body: str, entry: str, signature: str, offset: long };

let shared = false;
let active = false;
let loader = false;
let bindings: [str] = [];
let callbacks: [str] = [];
let soname = "";
let entries: [CExport] = [];
let prototypes: [str] = [];
let declarations: [str] = [];
let records: { str => str } = {};

def reset() -> void {
    entries = [];
    prototypes = [];
    declarations = [];
    records = {};
}

def configure(library: bool, path: str) -> void {
    active = false;
    loader = false;
    shared = library;
    soname = path[last_index_of(path, "/") + 1:];
    soname = soname[last_index_of(soname, "\\") + 1:];
    reset()
}

// Link-time discovery works for cached program bodies and packed std
// units alike. Merely importing std.ffi must not opt in to a dynamic ELF.
def select_image(refs: [str], linux_x64: bool) -> bool {
    loader = false;
    bindings = [];
    callbacks = [];
    for name in refs {
        if !name.starts_with("y_") { continue }
        if name.starts_with("y_os_ffi_") { loader = true }
        else if name.starts_with("y_ffi_bind_") {
            let sig = name[len("y_ffi_bind_"):];
            if !(sig in bindings) { bindings += sig }
        } else if name.starts_with("y_ffi_register_") {
            let sig = name[len("y_ffi_register_"):];
            if !(sig in callbacks) { callbacks += sig }
        }
    }
    active = shared || loader || len(bindings) > 0 || len(callbacks) > 0;
    // Only a static x64 Linux application needs the private UI/GPU
    // loader. In an FFI image libc already owns this thread's TLS.
    let host_libs = active && linux_x64 && ("y_os_lib_call" in refs || "y_os_lib_host" in refs);
    if host_libs { loader = true }
    host_libs
}

def outbound() -> bool { loader || len(bindings) > 0 }

def add_entry(name: str, body: str, signature: str, prototype: str) -> void {
    let entry = "y_ffi_entry_" + len(entries) as str;
    entries += { name, body, entry, signature, offset: 0 };
    prototypes += prototype;
}

// Function identifiers and typedefs share C's ordinary identifier space.
def reserve(name: str) -> void { records[name] = name; }

def add_record(key: str, name: str, fields: str) -> str {
    if let some(existing) = records[key] { return existing }
    let id = name;
    let i = len(declarations);
    while id == "" || id in records {
        id = "YRecord" + i as str;
        i++
    }
    declarations += "typedef struct " + id + " {\n" + fields + "} " + id + ";\n\n";
    records[key] = id;
    reserve(id);
    id
}

def header() -> str {
    "#pragma once\n#include <stdint.h>\n#include <stdbool.h>\n\n" +
    join(declarations, "") +
    "#ifdef __cplusplus\nextern \"C\" {\n#endif\n" +
    join(prototypes, "") + "#ifdef __cplusplus\n}\n#endif\n"
}

// The loader fills one slot per name. Eager binding needs no PLT.
// A .so has no process startup and no libc dependency unless it uses ffi.
def elf_imports() -> [str] {
    let names: [str] = [];
    if !shared { names += ["__libc_start_main", "exit"] }
    if loader { names += ["dlopen", "dlsym", "dlclose", "dlerror"] }
    names
}
