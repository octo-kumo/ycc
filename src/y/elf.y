import hard from "./harden.y";
import foreign from "./foreign.y";
// elf.y — minimal ELF64 writer for ycc output.

import elfenc from "./enc64.y";

// A symbol for -g's .symtab (push_sym), and a section appended past the
// loaded image (elf_debug; dwarf.y makes the .debug_* ones).
type ElfSym = { name: str, sec: long, off: long, size: long };
type ElfSec = { name: str, data: [byte] };

// Accommodate both 4 KiB and 64 KiB Linux AArch64 kernels.
def elf_page() -> long { if (target_is_aarch64()) { 65536 } else { 4096 } };

// File offset of the code: EHDR plus one PHDR, or two with a .bss. A sealed
// image starts its code on a page boundary, so the stub's labels and the
// encrypted range are page-aligned in memory as well as in the section.
def elf_code_off(bss_len: long, sealed: bool = false) -> long {
    if (sealed || hard.enabled(hard.NX | hard.CET | hard.RELRO | hard.HEAP)) { elf_page() }
    else if (bss_len > 0) { 176 } else { 120 }
};

// The R+E image's size in MEMORY, from the code's start: the code, the
// rodata and its 8-byte trailer, rounded up to a page. The tail past the last
// byte in the file is the loader's zero-fill (see the header).
def elf_mem_code(codesz: long, ro_len: long) -> long {
    let page = elf_page();
    let n = codesz + ro_len + 8;
    let trail = n % page;
    if (trail != 0) { n + page - trail } else { n }
};

// The same rounding for a file size that includes the headers (p_memsz).
def elf_memsz(filesz: long) -> long {
    let page = elf_page();
    let trail = filesz % page;
    if (trail != 0) { filesz + page - trail } else { filesz }
};

def elf_bss_from_ro(code_len: long, ro_len: long) -> long {
    elf_mem_code(code_len, ro_len) + elf_page() - code_len
};

def elf_base() -> long { hard.enabled(hard.PIE) ? 0 : 4194304 };

def phdr(out: [byte], kind: long, flags: long, off: long, addr: long, size: long, mem: long, align: long) -> void {
    push_le32(out, kind);
    push_le32(out, flags);
    push_le64(out, off);
    push_le64(out, addr);
    push_le64(out, addr);
    push_le64(out, size);
    push_le64(out, mem);
    push_le64(out, align);
};


// The first pages of the data segment are file-backed and RELRO. During
// relocation the loader writes a GOT here. After relocation neither code
// nor loader tables need to be writable. No PLT or absolute text fixups.
type LoadArea = { name: str, typ: long, flags: long, off: long, size: long, link: long, info: long, align: long, stride: long };
type LoadTables = { data: [byte], areas: [LoadArea] };

def elf_hash(s: str) -> long {
    let hash = 0;
    for c in s {
        hash = (hash << 4) + c;
        let top = hash & 0xf0000000;
        hash = (hash ^ (top >> 24)) & ~top
    }
    hash
}

def elf_tables(base: long, fini: long) -> LoadTables {
    let imports = foreign.elf_imports();
    let got = 8 * len(imports);
    let data: [byte] = [];
    push_zeros(data, got);
    let areas: [LoadArea] = [];
    let names: [byte] = [0];
    let tags: [long] = [];
    if len(imports) > 0 {
        tags += [1, len(names)]; // DT_NEEDED
        push_cstr(names, "libc.so.6")
    }
    if foreign.shared {
        tags += [14, len(names), 13, fini]; // DT_SONAME, DT_FINI
        push_cstr(names, foreign.soname)
    } else {
        tags += [21, 0, 0x6ffffffb, 0x08000001] // DT_DEBUG, DF_1_PIE | NOW
    }
    let sym: [byte] = [];
    let rela: [byte] = [];
    push_zeros(sym, 24);
    let nb = 1 + len(foreign.entries) / 4;
    let buckets: [long] = [];
    for i in 0..nb { buckets += 0 }
    let chain = [0];
    for i, name in imports {
        push_le32(sym, len(names));
        push_le32(sym, 18); // STB_GLOBAL | STT_FUNC, SHN_UNDEF
        push_zeros(sym, 16);
        push_cstr(names, name);
        chain += 0;
        push_le64(rela, base + 8*i);
        push_le64(rela, ((i+1) << 32) | (target_is_aarch64() ? 1025 : 6)); // GLOB_DAT
        push_le64(rela, 0)
    }
    for entry in foreign.entries {
        let bucket = elf_hash(entry.name) % nb;
        let next = buckets[bucket];
        buckets[bucket] = len(chain);
        chain += next;
        push_sym(sym, len(names), { name: entry.name, sec: 0, off: entry.offset, size: 0 }, 3, elf_page(), base, 1);
        push_cstr(names, entry.name)
    }
    // .text/.rodata/.bss always precede these sections (indices 1..3).
    areas += { name: ".dynstr", typ: 3, flags: 2, off: len(data), size: len(names), link: 0, info: 0, align: 1, stride: 0 };
    tags += [5, base + len(data), 10, len(names)];
    data += names;
    push_zeros(data, (-len(data)) & 7);
    areas += { name: ".dynsym", typ: 11, flags: 2, off: len(data), size: len(sym), link: 4, info: 1, align: 8, stride: 24 };
    tags += [6, base + len(data), 11, 24];
    data += sym;
    areas += { name: ".hash", typ: 5, flags: 2, off: len(data), size: 4 * (2+nb+len(chain)), link: 5, info: 0, align: 4, stride: 4 };
    tags += [4, base + len(data)];
    for word in [nb, len(chain)] + buckets + chain { push_le32(data, word) }
    push_zeros(data, (-len(data)) & 7);
    if got > 0 {
        areas += { name: ".got", typ: 1, flags: 3, off: 0, size: got, link: 0, info: 0, align: 8, stride: 8 };
        areas += { name: ".rela.dyn", typ: 4, flags: 2, off: len(data), size: len(rela), link: 5, info: 0, align: 8, stride: 24 };
        tags += [7, base + len(data), 8, len(rela), 9, 24];
        data += rela
    }
    tags += [30, 8, 0, 0]; // DF_BIND_NOW, DT_NULL
    areas += { name: ".dynamic", typ: 6, flags: 3, off: len(data), size: 8 * len(tags), link: 4, info: 0, align: 8, stride: 16 };
    for word in tags { push_le64(data, word) }
    { data, areas }
}

def elf_loader_size() -> long { elf_memsz(len(elf_tables(0, 0).data)) }

def elf_loader_cells() -> str {
    let out = "";
    for name in foreign.elf_imports() { out += "y_ffi_got_" + name + ":\n.zero 8\n" }
    out + ".zero " + (elf_loader_size() - len(foreign.elf_imports())*8) as str + "\n"
}

// Compiler role: serialize the final image as an ELF64 executable or DSO.
//
// Static images omit the section table without -g. Dynamic images retain
// their loader sections; -g appends the caller's symbols and debug data.
def elf_build(code: [byte], rodata: [byte], entry_off: long, bss_len: long, syms: [ElfSym], dsecs: [ElfSec],
        sealed: bool = false) -> [byte] {
    let code_off = elf_code_off(bss_len, sealed);
    let base = elf_base();
    let out: [byte] = [];
    let codesz = len(code);
    let ro_len = len(rodata);
    // What the file holds and what the loader maps. The difference is the
    // last page's zero-fill (elf_mem_code), and it is what the kernel used to
    // be handed as 7,727 literal zero bytes.
    let split = hard.enabled(hard.NX);
    let cet = hard.enabled(hard.CET);
    let ro_off = code_off + hard.ro_offset(codesz);
    let filesz = ro_off + ro_len + 8;
    let memsz = if (target_is_aarch64()) { filesz } else { elf_memsz(filesz) };
    let bss_vaddr = base + elf_mem_code(hard.ro_offset(codesz), ro_len) + elf_page();
    let entry = base + code_off + entry_off;
    // the .bss address is computed once, here, and handed down: the plain and
    // the -g build must not each have their own formula for it.
    let tables: LoadTables = { data: [], areas: [] };
    let interp = "";
    if foreign.active {
        tables = elf_tables(bss_vaddr + code_off, entry);
        if foreign.shared { entry = 0 }
        else { interp = target_is_aarch64() ? "/lib/ld-linux-aarch64.so.1" : "/lib64/ld-linux-x86-64.so.2" }
    }
    let dbg = elf_debug(code_off, codesz, ro_len, filesz, bss_vaddr, bss_len, syms, dsecs, tables);
    // EHDR
    let header: [byte] = [127, 69, 76, 70, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    out = push_bytes(out, header);
    out = push_le16(out, hard.enabled(hard.PIE) ? 3 : 2);
    out = push_le16(out, if (target_is_aarch64()) { 183 } else { 62 });
    out = push_le32(out, 1);
    out = push_le64(out, entry);
    out = push_le64(out, 64);
    out = push_le64(out, dbg.shoff);
    out = push_le32(out, 0);
    out = push_le16(out, 64);
    out = push_le16(out, 56);
    let phnum = 1;
    if (bss_len > 0) { phnum = 2; }
    if (split) { phnum += 3; }
    if (cet) { phnum += 2; }
    if foreign.active { phnum += 3 }
    if interp != "" { phnum++ }
    out = push_le16(out, phnum);
    out = dbg.shnum > 0 ? push_le16(out, 64) : push_le16(out, 0);
    out = push_le16(out, dbg.shnum);
    out = push_le16(out, dbg.shstrndx);
    let page = elf_page();
    if foreign.active {
        phdr(out, 6, 4, 64, 64, 56*phnum, 56*phnum, 8);
        if interp != "" {
            let pos = 64 + 56*phnum + (cet ? 32 : 0);
            phdr(out, 3, 4, pos, pos, len(interp)+1, len(interp)+1, 1)
        }
    }
    if (split) {
        phdr(out, 1, 4, 0, base, page, page, page);
        phdr(out, 1, 5, code_off, base + code_off, codesz, codesz, page);
        phdr(out, 1, 4, ro_off, base + ro_off, ro_len + 8, ro_len + 8, page);
    } else {
        phdr(out, 1, 5, 0, base, filesz, memsz, page);
    }
    if foreign.active {
        let addr = bss_vaddr + code_off;
        let dyn = tables.areas[len(tables.areas)-1];
        phdr(out, 1, 6, dbg.bss_foff, addr, dbg.bss_fsz, bss_len, page);
        phdr(out, 2, 6, dbg.bss_foff + dyn.off, addr + dyn.off, dyn.size, dyn.size, 8);
        phdr(out, 0x6474e552, 4, dbg.bss_foff, addr, dbg.bss_fsz, elf_memsz(dbg.bss_fsz), 1)
    } else if (bss_len > 0) {
        phdr(out, 1, 6, dbg.bss_foff, bss_vaddr, dbg.bss_fsz, code_off + bss_len, page);
    }
    if (split) { phdr(out, 0x6474e551, 6, 0, 0, 0, 0, 16); }
    if (cet) {
        let note = 64 + 56 * phnum;
        phdr(out, 0x6474e553, 4, note, base + note, 32, 32, 8);
        phdr(out, 4, 4, note, base + note, 32, 32, 8);
        // NT_GNU_PROPERTY_TYPE_0, one aligned FEATURE_1_AND descriptor.
        let kind = target_is_aarch64() ? 0xc0000000 : 0xc0000002;
        let flags = target_is_aarch64() || hard.shadow_stack ? 3 : 1;
        for word in [4, 16, 5, 0x00554e47, kind, 4, flags, 0] { push_le32(out, word); }
    }
    if interp != "" { push_cstr(out, interp) }
    if (len(out) < code_off) { out = push_zeros(out, code_off - len(out)); };
    out = push_bytes(out, code);
    out = push_zeros(out, ro_off - len(out));
    out = push_bytes(out, rodata);
    let trailer: [byte] = [0, 0, 0, 0, 0, 0, 0, 0];
    out = push_bytes(out, trailer);
    out += dbg.bytes;
    out
};

def elf_debug(code_off: long, codesz: long, ro_len: long, filesz: long, bss_vaddr: long, bss_len: long, syms: [ElfSym], dsecs: [ElfSec], tables: LoadTables) -> { bytes: [byte], shoff: long, shnum: long, shstrndx: long, bss_foff: long, bss_fsz: long } {
    if (len(syms) == 0 && len(tables.data) == 0) {
        let none_b: [byte] = [];
        { bytes: none_b, shoff: 0, shnum: 0, shstrndx: 0, bss_foff: 0, bss_fsz: 0 }
    } else {
        let base = elf_base();
        let ro_off = code_off + hard.ro_offset(codesz);
        // where the labels put the .bss (see the R+W PHDR in elf_build):
        // bss_vaddr already holds the base, and adding it again put every -g
        // .bss symbol 4 MiB away from its object
        let bss_addr = bss_vaddr + code_off;
        let bss_idx = 0;
        let symtab_idx = 3;
        if (bss_len > 0) {
            bss_idx = 3;
            symtab_idx = 4 + len(tables.areas);
        };
        let strtab: [byte] = [0];
        let symtab: [byte] = [];
        symtab = push_zeros(symtab, 24);
        let nlocal = 1;
        foreach (sy in syms) {
            if (sy.name != "_start") {
                symtab = push_sym(symtab, len(strtab), sy, bss_idx, base + code_off, bss_addr, 0);
                strtab = push_cstr(strtab, sy.name);
                nlocal++;
            };
        };
        foreach (sy in syms) {
            if (sy.name == "_start") {
                symtab = push_sym(symtab, len(strtab), sy, bss_idx, base + code_off, bss_addr, 1);
                strtab = push_cstr(strtab, sy.name);
            };
        };
        // section names, each at its offset in .shstrtab
        let shstr: [byte] = [0];
        let n_text = len(shstr);
        shstr = push_cstr(shstr, ".text");
        let n_ro = len(shstr);
        shstr = push_cstr(shstr, ".rodata");
        let n_bss = len(shstr);
        if (bss_len > 0) {
            shstr = push_cstr(shstr, ".bss");
        };
        let aux_names: [long] = [];
        for area in tables.areas {
            aux_names += len(shstr);
            push_cstr(shstr, area.name)
        }
        let n_sym = len(shstr);
        shstr = push_cstr(shstr, ".symtab");
        let n_str = len(shstr);
        shstr = push_cstr(shstr, ".strtab");
        let n_shs = len(shstr);
        shstr = push_cstr(shstr, ".shstrtab");
        let dnames: [long] = [];
        foreach (ds in dsecs) {
            dnames += len(shstr);
            shstr = push_cstr(shstr, ds.name);
        };
        let blob: [byte] = [];
        let bss_foff = 0;
        let bss_fsz = 0;
        let symtab_off = filesz;
        if (bss_len > 0) {
            bss_foff = elf_memsz(filesz);
            bss_fsz = 8;
            if (bss_len < 8) { bss_fsz = bss_len; };
            if len(tables.data) > 0 { bss_fsz = len(tables.data) }
            blob = push_zeros(blob, bss_foff + bss_fsz - filesz - len(tables.data));
            blob += tables.data;
            symtab_off = bss_foff + bss_fsz;
        };
        let strtab_off = symtab_off + len(symtab);
        let shstr_off = strtab_off + len(strtab);
        blob += symtab;
        blob += strtab;
        blob += shstr;
        let doffs: [long] = [];
        foreach (ds in dsecs) {
            doffs += filesz + len(blob);
            blob += ds.data;
        };
        blob = push_zeros(blob, ((8 - len(blob) % 8) % 8));
        let shoff = filesz + len(blob);
        // section headers
        blob = push_zeros(blob, 64);
        blob = push_shdr(blob, n_text, 1, 6, base + code_off, code_off, codesz, 0, 0, 1, 0);
        blob = push_shdr(blob, n_ro, 1, 2, base + ro_off, ro_off, ro_len, 0, 0, 1, 0);
        if (bss_len > 0) {
            let skip = elf_memsz(len(tables.data));
            blob = push_shdr(blob, n_bss, 8, 3, bss_addr + skip, bss_foff + len(tables.data), bss_len - skip, 0, 0, 8, 0);
        };
        for i, a in tables.areas {
            push_shdr(blob, aux_names[i], a.typ, a.flags, bss_addr + a.off, bss_foff + a.off, a.size, a.link, a.info, a.align, a.stride)
        };
        blob = push_shdr(blob, n_sym, 2, 0, 0, symtab_off, len(symtab), symtab_idx + 1, nlocal, 8, 24);
        blob = push_shdr(blob, n_str, 3, 0, 0, strtab_off, len(strtab), 0, 0, 1, 0);
        blob = push_shdr(blob, n_shs, 3, 0, 0, shstr_off, len(shstr), 0, 0, 1, 0);
        dsecs.foreach((ds, di) => {
            blob = push_shdr(blob, dnames[di], 1, 0, 0, doffs[di], len(ds.data), 0, 0, 1, 0);
        });
        { bytes: blob, shoff: shoff, shnum: symtab_idx + 3 + len(dsecs), shstrndx: symtab_idx + 2, bss_foff: bss_foff, bss_fsz: bss_fsz }
    }
};

// One Elf64_Sym: name offset, info (bind << 4 | type), other, section
// index, value (the address), size.
def push_sym(out: [byte], name_off: long, sy: ElfSym, bss_idx: long, text_addr: long, bss_addr: long, bind: long) -> [byte] {
    out = push_le32(out, name_off);
    if (sy.sec == 0) {
        out += elfenc.byte_of(bind * 16 + 2, 0) as byte;
        out += 0;
        out = push_le16(out, 1);
        out = push_le64(out, text_addr + sy.off);
    } else {
        out += elfenc.byte_of(bind * 16 + 1, 0) as byte;
        out += 0;
        out = push_le16(out, bss_idx);
        out = push_le64(out, bss_addr + sy.off);
    };
    out = push_le64(out, sy.size);
    out
};

// One Elf64_Shdr.
def push_shdr(out: [byte], name: long, typ: long, flags: long, addr: long, off: long, size: long, link: long, info: long, align: long, entsize: long) -> [byte] {
    out = push_le32(out, name);
    out = push_le32(out, typ);
    out = push_le64(out, flags);
    out = push_le64(out, addr);
    out = push_le64(out, off);
    out = push_le64(out, size);
    out = push_le32(out, link);
    out = push_le32(out, info);
    out = push_le64(out, align);
    out = push_le64(out, entsize);
    out
};

// A string's bytes plus its NUL terminator.
def push_cstr(out: [byte], s: str) -> [byte] {
    out += bytes(s);
    out += 0;
    out
};

def push_zeros(out: [byte], n: long) -> [byte] {
    for i in 0..n {
        out += 0;
    };
    out
};

def push_bytes(out: [byte], bytes: [byte]) -> [byte] {
    // NOTE: annotated `[byte]`, not a bare hole: a hole takes its element
    // type from the call site, and these buffers are always packed bytes.
    bytes.foreach((e) => {
        out += e;
    });
    out
};

def push_le16(out: [byte], v: long) -> [byte] {
    out += elfenc.byte_of(v, 0) as byte;
    out += elfenc.byte_of(v, 1) as byte;
    out
};

def push_le32(out: [byte], v: long) -> [byte] {
    out += elfenc.byte_of(v, 0) as byte;
    out += elfenc.byte_of(v, 1) as byte;
    out += elfenc.byte_of(v, 2) as byte;
    out += elfenc.byte_of(v, 3) as byte;
    out
};

def push_le64(out: [byte], v: long) -> [byte] {
    out += elfenc.byte_of(v, 0) as byte;
    out += elfenc.byte_of(v, 1) as byte;
    out += elfenc.byte_of(v, 2) as byte;
    out += elfenc.byte_of(v, 3) as byte;
    out += elfenc.byte_of(v, 4) as byte;
    out += elfenc.byte_of(v, 5) as byte;
    out += elfenc.byte_of(v, 6) as byte;
    out += elfenc.byte_of(v, 7) as byte;
    out
};

export { elf_base, elf_build, elf_code_off, elf_bss_from_ro, ElfSec, ElfSym, push_bytes, push_le16, push_le32,
    push_le64, push_zeros, push_cstr, elf_loader_size, elf_loader_cells };
