// scratch: the harness runs this fixture in a scratch directory (relative paths)
// The loaders behind std.ui and std.gpu zeroed .bss only to p_memsz. ld.so
// allocates from the rest of that page and expects zeros, as the kernel leaves
// them; section headers from the file made glibc 2.39 and older crash.
import std.fs;
import std.syslib as ui;
import gpu from "../../../src/y/std/gpu/gpu_dl.y";

def put(b: [byte], at: long, v: long, n: long) -> void {
    for i in 0..n { b[at + i] = ((v >> (i * 8)) & 255) as byte }
}

// One header page, then one page of 0xaa. Only its first 0x100 bytes are data.
def image(memsz: long) -> [byte] {
    let b: [byte] = [0xaa as byte; 0x2000];
    put(b, 0, 0x464c457f, 4);
    put(b, 18, 62, 2);
    put(b, 32, 64, 8);
    put(b, 56, 1, 2);
    put(b, 64, 1, 4);
    put(b, 68, 6, 4);
    put(b, 72, 0x1000, 8);
    put(b, 80, 0x1000, 8);
    put(b, 96, 0x100, 8);
    put(b, 104, memsz, 8);
    b
}

def count(at: long, n: long, want: long) -> long {
    let hits = 0;
    for i in 0..n {
        let p: *byte = ptr_from(at + i);
        if *p as long == want { hits++ }
    }
    hits
}

def check(name: str, load: (long, long) -> long, memsz: long, mapped: long) -> void {
    let wrote = try fs.write("image", image(memsz)) catch e => 0;
    let f = try fs.open("image") catch e => { fd: -1 };
    let hdr: [byte] = [0 as byte; 4096];
    let base = load(f.fd, ptr_addr(&hdr[0]));
    f.close();
    if wrote != 0x2000 || base == 0 { println(name + ": not mapped"); return }
    let data = base + 0x1000;
    println(f"{name}: {count(data, 0x100, 0xaa)} data, {count(data + 0x100, mapped - 0x100, 0)} zero")
}

check("ui bss in page", (fd, hdr) => ui.map_elf(fd, hdr), 0x180, 0x1000);
check("ui bss past it", (fd, hdr) => ui.map_elf(fd, hdr), 0x1800, 0x2000);
check("gpu bss in page", (fd, hdr) => gpu.map_elf(fd, hdr), 0x180, 0x1000);
check("gpu bss past it", (fd, hdr) => gpu.map_elf(fd, hdr), 0x1800, 0x2000);
