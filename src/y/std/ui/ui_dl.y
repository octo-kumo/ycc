// std/ui/ui_dl.y -- calling the system's shared libraries from a static program.
//
//     if dl.ready() {
//         let f = dl.sym("libX11.so.6", "XOpenDisplay");
//         let d = dl.call1(f, 0);
//     }
//
// On Windows this is the runtime's own LoadLibrary/GetProcAddress door
// (y_os_gui_sym, y_os_gui_call). A native FFI image reuses its loader.
// Otherwise a Linux program made by ycc is a static ELF
// with no libc, and GPU drivers are shared libraries, so `ready` brings the
// dynamic world in: it maps the system's own ld.so, describes to it a tiny
// program (built here, in memory) that needs libc and imports dlopen and dlsym,
// runs it on a stack of its own, and takes control back at that program's
// "entry point". From then on every library can be opened.
//
// Nothing here allocates on the Y heap. Anything unusual (another libc, another
// CPU, a hardened process that may not map code) makes `ready` answer false and
// the caller draws in software.
//
// This is also where the library asks what it runs on (`windows`, `web`): a std unit is
// compiled once for every target, so it finds out from the runtime it was linked with.
import std.env;

export { ready, sym, call, call0, call1, call2, call3, call4, cstr, contains_at, map_file, map_elf, windows, web, macos };

let state = 0;                          // 0 not tried, 1 ready, -1 not available
let f_dlopen = 0;
let f_dlsym = 0;
let A: [long; 24] = [0; 24];            // the argument block of a call
let S: [long; 1024] = [0; 1024];        // C strings, a ring of 8 KiB
let s_at = 0;
let LIB_KEY: [long; 16] = [0; 16];      // opened libraries: name hash, handle
let LIB_VAL: [long; 16] = [0; 16];
let libs = 0;
let libc_fs = 0;                        // standalone glibc TLS or the host loader cookie; 0 before boot

// ------------------------------------------------------------------- memory ----

def peek(p: long) -> long { let q: *long = ptr_from(p); *q }
def poke(p: long, v: long) -> void { let q: *long = ptr_from(p); *q = v; }
def r8(p: long) -> long { let q: *byte = ptr_from(p); *q as long }
def w8(p: long, v: long) -> void { let q: *byte = ptr_from(p); *q = v as byte; }
def r16(p: long) -> long { let q: *u16 = ptr_from(p); *q as long }
def r32(p: long) -> long { let q: *u32 = ptr_from(p); *q as long }
def w32(p: long, v: long) -> void { let q: *u32 = ptr_from(p); *q = v as u32; }

/** The address of a NUL-terminated copy of `s`. It lives until some 8 KiB of
later copies, so pass it straight to a call. */
def cstr(s: str) -> long {
    let n = len(s);
    if n > 4000 { n = 4000 }
    if s_at + n + 1 > 8192 { s_at = 0 }
    let at = ptr_addr(&S[0]) + s_at;
    for i in 0..n { w8(at + i, s[i] as long) }
    w8(at + n, 0);
    s_at += (n + 8) & -8;
    at
}

/** True when the C string at `p` contains `s`. */
def contains_at(p: long, s: str) -> bool {
    if p == 0 { return false }
    let at = p;
    while r8(at) != 0 {
        let i = 0;
        while i < len(s) && r8(at + i) == s[i] as long { i++; }
        if i == len(s) { return true }
        at++;
    }
    false
}

// --------------------------------------------------------------- Linux calls ----

def map(at: long, n: long, prot: long, flags: long, fd: long, off: long) -> long {
    os_call("y_os_map", at, n, prot, flags, fd, off)
}
def bad(r: long) -> bool { r < 0 && r > -4096 }

def open_ro(path: str) -> long { os_call("y_os_openat", -100, path, len(path), 0x80000, 0) }
def shut(fd: long) -> void { os_call("y_os_close", fd); }

// Read up to `cap` bytes of `fd` into `at`; how many came.
def fill(fd: long, at: long, cap: long) -> long {
    let n = 0;
    while n < cap {
        let to: *byte = ptr_from(at + n);
        let r = os_call("y_os_read", fd, to, cap - n);
        if r <= 0 { break }
        n += r;
    }
    n
}

/** The address of a file mapped for the life of the program, or 0. */
def map_file(path: str) -> long {
    let fd = open_ro(path);
    if fd < 0 { return 0 }
    let n = os_call("y_os_lseek", fd, 0, 2);
    let at = n > 0 ? map(0, n, 1, 2, fd, 0) : -1;
    shut(fd);
    bad(at) ? 0 : at
}

// Map every PT_LOAD of the ELF file `fd` where the kernel likes it: the load
// base, or 0.
def map_elf(fd: long, hdr: long) -> long {
    if fill(fd, hdr, 4096) < 1024 { return 0 }
    if r32(hdr) != 0x464c457f || r16(hdr + 18) != 62 { return 0 }
    let ph = hdr + peek(hdr + 32);
    let n = r16(hdr + 56);
    let top = 0;
    for i in 0..n {
        let p = ph + i * 56;
        if r32(p) == 1 { top = max(top, peek(p + 16) + peek(p + 40)) }
    }
    let base = map(0, (top + 4095) & -4096, 0, 0x22, -1, 0);
    if bad(base) { return 0 }
    for i in 0..n {
        let p = ph + i * 56;
        if r32(p) == 1 {
            let f = r32(p + 4);
            let prot = ((f & 4) >> 2) | (f & 2) | ((f & 1) << 2);
            let va = peek(p + 16);
            let skew = va & 4095;
            let fsz = peek(p + 32);
            let msz = peek(p + 40);
            let at = base + va - skew;
            if bad(map(at, fsz + skew, prot, 0x12, fd, peek(p + 8) - skew)) { return 0 }
            if msz > fsz {
                let z = base + va + fsz;
                let page = (z + 4095) & -4096;
                let end = base + va + msz;
                // Zero the whole page, as the kernel does, even past `end`: ld.so
                // allocates from there before it has malloc and expects zeros.
                while z < page { w8(z, 0); z++; }
                if end > page && bad(map(page, (end - page + 4095) & -4096, prot, 0x32, -1, 0)) { return 0 }
            }
        }
    }
    base
}

let img = 0;                            // the described program, two pages
let img_str = 0;

def add_str(s: str) -> long {
    let at = img_str;
    for i in 0..len(s) { w8(img + 0x800 + at + i, s[i] as long) }
    w8(img + 0x800 + at + len(s), 0);
    img_str = at + len(s) + 1;
    at
}

def phdr(i: long, kind: long, flags: long, off: long, n: long) -> void {
    let p = img + i * 56;
    w32(p, kind);
    w32(p + 4, flags);
    poke(p + 8, off);
    poke(p + 16, off);
    poke(p + 24, off);
    poke(p + 32, n);
    poke(p + 40, n);
    poke(p + 48, 8);
}

def dyn(i: long, tag: long, v: long) -> void {
    poke(img + 0x200 + i * 16, tag);
    poke(img + 0x208 + i * 16, v);
}

const IMG_GOT = 0x700;

// The program ld.so is asked to start: libc.so.6 needed, dlopen and dlsym
// imported into two words. Offsets are its addresses, as in any PIE.
def describe(interp: str) -> void {
    img_str = 1;
    let need = add_str("libc.so.6");
    let s_open = add_str("dlopen");
    let s_sym = add_str("dlsym");
    let at_interp = 0x800 + add_str(interp);
    phdr(0, 6, 4, 0, 5 * 56);
    phdr(1, 3, 4, at_interp, len(interp) + 1);
    phdr(2, 1, 6, 0, 0x2000);
    phdr(3, 2, 6, 0x200, 0x200);
    phdr(4, 0x6474e551, 6, 0, 0);
    // two undefined global symbols, and a GLOB_DAT relocation for each
    w32(img + 0x500 + 24, s_open);
    w8(img + 0x500 + 28, 0x10);
    w32(img + 0x500 + 48, s_sym);
    w8(img + 0x500 + 52, 0x10);
    for i in 0..2 {
        poke(img + 0x600 + i * 24, IMG_GOT + i * 8);
        poke(img + 0x608 + i * 24, ((i + 1) << 32) | 6);
        poke(img + 0x610 + i * 24, 0);
    }
    dyn(0, 1, need);
    dyn(1, 5, 0x800);
    dyn(2, 6, 0x500);
    dyn(3, 7, 0x600);
    dyn(4, 8, 48);
    dyn(5, 9, 24);
    dyn(6, 10, img_str);
    dyn(7, 11, 24);
    dyn(8, 30, 8);
    dyn(9, 0x6ffffffb, 1);
    dyn(10, 0, 0);
}

const STACK = 0x800000;

let entry_at = 0;                       // where on that stack AT_ENTRY's value goes
let user_fs = false;                    // Linux AT_HWCAP2.FSGSBASE, not CPUID alone

// The stack a kernel would have made for that program: argc, argv, the
// environment, the auxiliary vector.
def build_stack(ldbase: long) -> long {
    let lo = map(0, STACK, 3, 0x4022, -1, 0);
    if bad(lo) { return 0 }
    let text = lo + STACK - 0x40000;             // strings and the raw vectors
    w8(text, 'y' as long);
    let vars = env.entries();
    let aux = text + 0x31000;
    let fd = open_ro("/proc/self/auxv");
    let aux_n = fill(fd, aux, 4096);
    shut(fd);
    // argc, argv, 0, env.., 0, auxv.. (all quadwords; the start 16-aligned)
    let words = 3 + len(vars) + 1 + aux_n / 8 + 2;
    let sp = (text - words * 8 - 64) & -16;
    poke(sp, 1);
    poke(sp + 8, text);
    poke(sp + 16, 0);
    let w = sp + 24;
    let at = text + 16;
    for v in vars {
        if at + len(v) + 1 > aux { break }
        poke(w, at);
        w += 8;
        for i in 0..len(v) { w8(at + i, v[i] as long) }
        w8(at + len(v), 0);
        at += len(v) + 1;
    }
    poke(w, 0);
    w += 8;
    let k = 0;
    while k + 16 <= aux_n {
        let tag = peek(aux + k);
        let v = peek(aux + k + 8);
        if tag == 3 { v = img }
        else if tag == 4 { v = 56 }
        else if tag == 5 { v = 5 }
        else if tag == 7 { v = ldbase }
        else if tag == 9 { entry_at = w + 8; }
        else if tag == 26 { user_fs = (v & 2) != 0; }
        poke(w, tag);
        poke(w + 8, v);
        w += 16;
        k += 16;
        if tag == 0 { break }
    }
    sp
}

def boot() -> bool {
    libc_fs = os_call("y_os_lib_host", &f_dlopen, &f_dlsym);
    if libc_fs > 0 { return true }
    let path = "/lib64/ld-linux-x86-64.so.2";
    let fd = open_ro(path);
    if fd < 0 {
        path = "/lib/x86_64-linux-gnu/ld-linux-x86-64.so.2";
        fd = open_ro(path);
    }
    if fd < 0 { return false }
    img = map(0, 0x2000, 3, 0x22, -1, 0);
    if bad(img) { shut(fd); return false }
    let hdr = img + 0x1000;
    let base = map_elf(fd, hdr);
    let entry = peek(hdr + 24);
    shut(fd);
    if base == 0 { return false }
    describe(path);
    // AT_BASE stays 0 (0 = the program was not started by the kernel's own copy
    // of an interpreter): ld.so finds itself, and only reads the value here.
    entry_at = 0;
    let sp = build_stack(base);
    if sp == 0 || entry_at == 0 { return false }
    let slot: *long = ptr_from(entry_at);
    let fs = os_call("y_os_lib_start", base + entry, sp, slot);
    if fs <= 0 { return false }
    // A negative cookie requests the user-mode switch in y_os_lib_call.
    libc_fs = user_fs ? -fs : fs;
    f_dlopen = peek(img + IMG_GOT);
    f_dlsym = peek(img + IMG_GOT + 8);
    f_dlopen != 0 && f_dlsym != 0
}

// --------------------------------------------------------------------- calls ----

let on_windows = 0;                     // 0 not asked, 1 yes, -1 no
let on_web = 0;
let on_mac = 0;
/** True when the linked AppKit host owns the main thread. */
def macos() -> bool {
    if on_mac == 0 {
        let name = "appkit.open";
        let p: *byte = ptr_from(cstr(name));
        on_mac = os_call("y_os_host_sym", p, len(name)) > 0 ? 1 : -1;
    }
    on_mac > 0
}
/** True in a Windows program. */
def windows() -> bool {
    if on_windows == 0 { on_windows = win_sym("kernel32.dll", "GetModuleHandleA") != 0 ? 1 : -1; }
    on_windows > 0
}
/** True in a program a JavaScript host runs: a browser page, or Bun. */
def web() -> bool {
    if on_web == 0 {
        let name = "web.eval";
        on_web = os_call("y_os_host_sym", name, len(name)) > 0 ? 1 : -1;
    }
    on_web > 0
}

/** True when shared libraries can be called; the first call sets that up. */
def ready() -> bool {
    if windows() { return true }
    if web() || macos() { return false }
    if state == 0 { state = boot() ? 1 : -1; }
    state > 0
}

/** fn(args[0], .., args[n-1]); the block must hold at least six longs.
The x64 bridges also mirror words 0 and 1 in XMM0 and XMM1 for fixed
(float, float) functions such as glPolygonOffset. Pass raw f32 bits, one
per word. This is not a general mixed-argument or variadic ABI. */
def call(fn: long, args: *long, n: long) -> long {
    if libc_fs == 0 { return os_call("y_os_gui_call", fn, args, n) }
    os_call("y_os_lib_call", fn, args, n, libc_fs)
}

def library(name: str) -> long {
    let h = 5381;
    for c in name { h = h * 33 + c as long }
    for i in 0..libs { if LIB_KEY[i] == h { return LIB_VAL[i] } }
    A[0] = cstr(name);
    A[1] = 2;                           // RTLD_NOW, local
    let lib = call(f_dlopen, &A[0], 2);
    if libs < 16 {
        LIB_KEY[libs] = h;
        LIB_VAL[libs] = lib;
        libs++;
    }
    lib
}

def win_sym(lib: str, name: str) -> long {
    let d: *byte = ptr_from(cstr(lib));
    let n: *byte = ptr_from(cstr(name));
    os_call("y_os_gui_sym", d, n)
}

/** The address of `name` in library `lib`, or 0. */
def sym(lib: str, name: str) -> long {
    if windows() { return win_sym(lib, name) }
    if !ready() { return 0 }
    let l = library(lib);
    if l == 0 { return 0 }
    A[0] = l;
    A[1] = cstr(name);
    call(f_dlsym, &A[0], 2)
}

def call0(fn: long) -> long { call(fn, &A[0], 0) }
def call1(fn: long, a: long) -> long { A[0] = a; call(fn, &A[0], 1) }
def call2(fn: long, a: long, b: long) -> long { A[0] = a; A[1] = b; call(fn, &A[0], 2) }
def call3(fn: long, a: long, b: long, c: long) -> long { A[0] = a; A[1] = b; A[2] = c; call(fn, &A[0], 3) }
def call4(fn: long, a: long, b: long, c: long, d: long) -> long {
    A[0] = a;
    A[1] = b;
    A[2] = c;
    A[3] = d;
    call(fn, &A[0], 4)
}
