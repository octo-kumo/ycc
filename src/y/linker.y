// Reachability, architecture blocks, relocation, and final program assembly.
import foreign from "./foreign.y";
import bridge from "./call_bridge.y";
import elf from "./elf.y";
import xsize from "./x64_size.y";
import outline from "./x64_outline.y";

// The ordinary runtime (including packed copies) pays nothing for FFI.
// Only an outbound link extends the conservative root walk. Calls from C
// run on the host stack, so stopped Y callers are not necessarily above
// the active frame, nor even on the same thread.
def foreign_runtime(ir: [long], track: bool) -> [long] {
    let out: [long] = [];
    let at = 0;
    while at < len(ir) {
        for j in at..at+insn.IR_W { out += ir[j] }
        if ir[at] == insn.IR_LABEL {
            let label = lname(ir[at+1]);
            if label == "ygr_bss" && foreign.outbound() {
                out = insn.ir_push(out, insn.F_CALL_L, lbl_new("y_ffi_roots"), 0, 0, 0, 0, 0, 0)
            } else if track && (label == "y_alloc_map" || label == "y_gc_unmap") {
                // Wrap *below* guard pages. All callers, including the
                // metadata arena, then go through the same ownership list.
                out[len(out)-insn.IR_W+1] = lbl_new(label + "_raw")
            }
        }
        at += insn.IR_W
    }
    out
}

// Link after pruning: a cached body is identical whether or not some
// other linked unit eventually opts into the native loader.
def foreign_main(ir: [long]) -> [long] {
    let out: [long] = [];
    let first = true;
    let at = 0;
    while at < len(ir) {
        let f = ir[at];
        if first && f == insn.F_PUSH_R { first = false }
        if first && !target_is_windows() && f == insn.F_MOV_R_R && ir[at+1] == insn.R_RSP && ir[at+3] == insn.R_RAX {
            out = insn.ir_push(out, insn.F_MOV_P_R, -1, -1, 1, 0, lbl_new("y_ffi_initial"), insn.R_RAX, 64)
        } else if f == insn.F_SYSCALL && at+insn.IR_W == len(ir) {
            out = insn.ir_push(out, insn.F_CALL_L, lbl_new("y_ffi_exit"), 0, 0, 0, 0, 0, 0)
        } else {
            for j in at..at+insn.IR_W { out += ir[j] }
            if f == insn.F_CALL_L && (lname(ir[at+1]) == "y_argv_win" || lname(ir[at+1]) == "y_argv_init") {
                out = insn.ir_push(out, insn.F_MOV_R_P, insn.R_RAX, 64, -1, -1, 1, 0, lbl_new("y_ffi_argv"))
            }
        }
        at += insn.IR_W
    }
    out
}

// ── tree shaking ────────────────────────────────────────────────────────

def is_id_b(c: long) -> bool {
    // letters, digits, `_`, `$` and `.` (a module's names are qualified:
    // `yfn_12_fs.exists$3`); most bytes are lowercase, decided first
    if (c >= 'a') { c <= 'z' }
    else if (c >= 'A') { c <= 'Z' || c == '_' }
    else if (c >= '0') { c <= '9' }
    else { c == '$' || c == '.' }
};

// First non-blank offset in [i, hi); blank means space (the asm dialect
// indents with spaces) or end of range.
def skip_sp(b: [byte], i: long, hi: long) -> long {
    let p = i;
    while (true) {
        if (p >= hi) {
            break;
        } else {
            if (b[p] == ' ') {
                p = p + 1;
            } else {
                break;
            };
        };
    };
    p
};

// End of the identifier at offset `i` (a leading `$` — an assembly
// immediate like `$ystr_end-ystr` — is not part of the name).
def tok_end_b(b: [byte], i: long, hi: long) -> long {
    let p = i;
    if (p < hi) {
        if (b[p] == '$') { p = p + 1; }
    }
    while (true) {
        if (p >= hi) {
            break;
        } else {
            if (is_id_b(b[p])) {
                p = p + 1;
            } else {
                break;
            };
        };
    };
    p
};

// The identifier at offset `i`, or "".
def tok_at_b(text: str, b: [byte], i: long, hi: long) -> str {
    let s = i;
    if (s < hi) {
        if (b[s] == '$') { s = s + 1; }
    }
    let e = tok_end_b(b, i, hi);
    if (e > s) { text[s:e] } else { "" }
};

def tok_push(out: [str], t: str) -> [str] {
    if (len(t) == 0) { out } else { out += t }
};

def sse_mnemonic(w: str) -> bool {
    let n = len(w);
    if (n < 5) {
        false
    } else {
        let a = w[n - 2];
        let b = w[n - 1];
        (a == 115 && b == 100) || (a == 100 && b == 115)
    }
};

// Every symbol one line [lo, hi) references: call/lea/jump operands and
// both labels of a computed immediate (`mov $A-B, ...`). Dispatch on the
// mnemonic — this walks every line of the emitted text, so no searching.
def line_refs_b(text: str, b: [byte], lo: long, hi: long, out: [str], want_jumps: bool) -> [str] {
    let p = skip_sp(b, lo, hi);
    if (p >= hi) {
        out
    } else {
        let w = tok_at_b(text, b, p, hi);
        let op = skip_sp(b, (tok_end_b(b, p, hi)), hi);
        if (w == "call") {
            out = tok_push(out, tok_at_b(text, b, op, hi));
        } else if (w == "lea") {
            out = tok_push(out, tok_at_b(text, b, op, hi));
        } else if (w == "mov" || sse_mnemonic(w)) {
            let q = p;
            while (true) {
                if (q >= hi) {
                    break;
                } else {
                    if (b[q] == '$') {
                        break;
                    } else {
                        q = q + 1;
                    };
                };
            };
            if (q < hi) {
                out = tok_push(out, (tok_at_b(text, b, q, hi)));
                let after = tok_end_b(b, q, hi);
                if (after < hi) {
                    if (b[after] == '-') {
                        out = tok_push(out, tok_at_b(text, b, after + 1, hi));
                    }
                }
            };
            if (w != "mov") {
                let t1 = tok_at_b(text, b, op, hi);
                if (t1 != "") {
                    out = tok_push(out, t1);
                };
                let q2 = op;
                let seen = false;
                while (q2 < hi && !seen) {
                    if (b[q2] == ',' || b[q2] == '$') {
                        seen = true;
                    } else {
                        q2 = q2 + 1;
                    };
                };
                if (seen && b[q2] == ',') {
                    let t2 = tok_at_b(text, b, skip_sp(b, q2 + 1, hi), hi);
                    if (t2 != "") {
                        out = tok_push(out, t2);
                    }
                }
            }
        } else {
            if (want_jumps) {
                if (w[:1] == "j") {
                    out = tok_push(out, tok_at_b(text, b, op, hi));
                }
            }
        };
        out
    }
};

// Every symbol a byte range references, line by line.
def refs_range(text: str, b: [byte], lo: long, hi: long, out: [str], want_jumps: bool) -> [str] {
    let ls = lo;
    let i = lo;
    let res = out;
    while (i < hi) {
        if (b[i] == '\n') {
            if (!directive_line_b(b, ls)) {
                res = line_refs_b(text, b, ls, i, res, want_jumps);
            };
            ls = i + 1;
        }
        i = i + 1;
    };
    if (ls < hi) {
        if (!directive_line_b(b, ls)) {
            res = line_refs_b(text, b, ls, hi, res, want_jumps);
        };
    }
    res
};

def directive_line_b(b: [byte], ls: long) -> bool {
    if (ls < len(b)) { b[ls] == '.' } else { false }
};

// `text_refs` (the text scan that answered this over a body's text) is gone:
// the items say all of it, and asking twice was the same answer twice. The
// text scans below stay, because arch_consts and the arch asm are still text.

// ── the same three questions, asked of a body's ITEMS ────────────────────

// Every symbol the items `ir` reference. A `mov lbl(%rip), %rax` names a
// label too, but it did not when the answer came out of the text (the `mov`
// arm only looks for `$A-B`), and the difference is what the shake prunes
// with -- so the mnemonic decides, as it did.
def ir_refs(ir: [long]) -> [str] {
    let out: [str] = [];
    let compact = compact_ir(ir);
    let at = compact ? 1 : 0;
    while (at < len(ir)) {
        if (ir[at] < insn.IR_LABEL) {
            // a form: walk its operands by kind
            out = ir_refs_item(ir, at, out);
        };
        at += compact ? 1 + len(insn.ir_layout(ir[at])) : insn.IR_W;
    };
    out
};

def ir_refs_item(ir: [long], at: long, out: [str]) -> [str] {
    let wire = insn.ir_layout(ir[at]);
    for w in 0..len(wire) {
        if (wire[w] == 'l') { out = ir_refs_push(out, lname(ir[at + 1 + w])); };
    };
    out
};

// ── dead global initializers ────────────────────────────────────────────
// Collect reads and remember which bodies contain initializer ranges. Only
// those bodies need another decode when the dead cells become known.
def cell_reads(ir: [long], out: [str], pool: SizePool?) -> bool {
    let marked = false;
    let compact = compact_ir(ir);
    let at = compact ? 1 : 0;
    while (at < len(ir)) {
        let f = ir[at];
        if f == insn.F_MOV_I_R {
            if let some(p) = pool { xsize.count_word(p, ir, at) }
        } else if f == insn.IR_LABEL && !marked {
            marked = lname(ir[at + 1]).starts_with("ygiS_")
        } else if (f < insn.IR_LABEL) {
            let form = insn.ir_form(f);
            let kinds = form.kinds;
            let wp = at + 1;
            for i in 0..len(kinds) {
                let k = kinds[i];
                if (k == insn.O_MEM || k == insn.O_MEM0) {
                    if (!((i == len(kinds) - 1) && form.mn == "mov")) {
                        let nm = lname(ir[wp + 4]);
                        if (len(nm) > 0) { out += nm; };
                    };
                } else if (k == insn.O_LBL) {
                    if (!((i == len(kinds) - 1) && form.mn == "mov")) {
                        let nm = lname(ir[wp]);
                        if (len(nm) > 0) { out += nm; };
                    };
                };
                wp = wp + insn.ir_kind_words(k);
            };
        };
        at += compact ? 1 + len(insn.ir_layout(f)) : insn.IR_W;
    };
    marked
};

// The cell an initializer mark names, or "" for a label that is not a mark.
// `start` picks the opening one.
def mark_cell(nm: str, start: bool) -> str {
    let pre = start ? "ygiS_" : "ygiE_";
    if (len(nm) > len(pre) && nm[:len(pre)] == pre) { nm[len(pre):] } else { "" }
};

def mark_end(ir: [long], a: long, cell: str) -> long {
    let at = a + insn.IR_W;
    let out = -1;
    while (at < len(ir) && out < 0) {
        if (ir[at] == insn.IR_LABEL) {
            if (mark_cell(lname(ir[at + 1]), false) == cell) { out = at; };
        };
        at = at + insn.IR_W;
    };
    out
};

def range_is_pure(ir: [long], a: long, b: long, cell: str) -> bool {
    let ok = true;
    let at = a;
    while (at <= b && ok) {
        let f = ir[at];
        if (f == insn.IR_TEXT) { ok = false; }
        else if (f < insn.IR_LABEL) {
            let form = insn.ir_form(f);
            let kinds = form.kinds;
            if (form.mn == "call") {
                if (lname(ir[at + 1]) != "y_alloc") { ok = false; };
            } else if (len(kinds) > 0 && form.mn == "mov" && kinds[len(kinds) - 1] == insn.O_MEM) {
                let wp = at + 1;
                for i in 0..len(kinds) - 1 { wp = wp + insn.ir_kind_words(kinds[i]); };
                let nm = lname(ir[wp + 4]);
                if (len(nm) > 0 && nm != cell) { ok = false; };
            } else if (len(kinds) > 0 && form.mn == "mov" && kinds[len(kinds) - 1] == insn.O_LBL) {
                let wp = at + 1;
                for i in 0..len(kinds) - 1 { wp = wp + insn.ir_kind_words(kinds[i]); };
                let nm = lname(ir[wp]);
                if (len(nm) > 0 && nm != cell) { ok = false; };
            };
        };
        at = at + insn.IR_W;
    };
    ok
};

def ir_drop_inits(ir: [long], dead: [str]) -> [long] {
    if (target_is_kernel()) { return ir; };

    let out: [long] = [];
    let at = 0;
    let keep_from = 0;
    let skipping = "";
    let dropped = false;
    while (at < len(ir)) {
        if (ir[at] == insn.IR_LABEL) {
            let nm = lname(ir[at + 1]);
            let s0 = mark_cell(nm, true);
            let e0 = mark_cell(nm, false);
            if (len(s0) > 0 && len(skipping) == 0 && name_in(dead, s0)) {
                let e_at = mark_end(ir, at, s0);
                if (e_at >= 0 && range_is_pure(ir, at, e_at, s0)) {
                    // keep the run before the mark, then skip to its pair
                    out += ir[keep_from:at];
                    skipping = s0;
                    dropped = true;
                };
            } else if (len(e0) > 0 && e0 == skipping) {
                skipping = "";
                keep_from = at + insn.IR_W;
            };
        };
        at += insn.IR_W;
    };
    // The runs are copied by SLICE and appended with `+=`: appending word by
    // word is what the rodata comment above calls out -- each append copies
    // the whole accumulator, and on a self-compilation that is 1.4MB of items
    // copied 175,000 times, which runs the compiler out of memory.
    if (!dropped) { return ir; };
    if (len(skipping) == 0) { out += ir[keep_from:len(ir)]; };
    out
};

// tok_push's rule (an empty token is no name) -- which is how the text scans
// dropped the pseudo-operands a non-label `lea` used to contribute.
def ir_refs_push(out: [str], nm: str) -> [str] {
    if (len(nm) == 0) { out } else { out += nm }
};

// The label a line [lo, hi) defines, or "".
def label_at(text: str, b: [byte], lo: long, hi: long) -> str {
    let p = skip_sp(b, lo, hi);
    let e = tok_end_b(b, p, hi);
    let lab = "";
    if (e > p) {
        if (e < hi) {
            if (b[e] == ':') {
                let s = p;
                if (b[s] == '$') { s = s + 1; }
                lab = text[s:e];
            }
        }
    }
    lab
};

// A line that is data, not code: blank lines, directives, or a bare label
// (possibly followed by data on the same line).
def is_data_line_b(text: str, b: [byte], lo: long, hi: long) -> bool {
    let lab = label_at(text, b, lo, hi);
    let p = skip_sp(b, lo, hi);
    if (len(lab) > 0) {
        p = skip_sp(b, p + 1 + len(lab), hi);
    }
    if (p >= hi) {
        true
    } else {
        b[p] == '.'
    }
};

// Does a block [lo, hi) run into the next one? Only when its last
// instruction is not a transfer; `ret`/`jmp`/`syscall` end the block (the
// trap stubs end in an exit syscall and must not drag the file along).
def block_falls_b(text: str, b: [byte], lo: long, hi: long) -> bool {
    let end = hi;
    let falls = true;
    let go = true;
    while (go) {
        // start of the last line in [lo, end)
        let p = lo;
        for i in lo..end {
            if (b[i] == '\n') {
                p = i + 1;
            }
        };
        let s = skip_sp(b, p, end);
        if (s >= end) {
            // blank line: drop it and look at the line before
            if (p > lo) {
                end = p - 1;
            } else {
                go = false;
            };
        } else {
            go = false;
            let w = tok_at_b(text, b, s, end);
            if (w == "ret") { falls = false; }
            else if (w == "jmp") { falls = false; }
            else if (w == "syscall") { falls = false; }

        };
    };
    falls
};

// ── name -> index, for the tree shaker ───────────────────────────────────

def namemap_build(names: [str]) -> [AsmLabel] {
    let m = asm.labmap_new(len(names) * 2 + 16);
    for i, name in names {
        if name != "" { asm.labmap_put(m, name, i, 0) }
    }
    m
};

// Index of `name` among the names it was built from, or -1.
def namemap_get(m: [AsmLabel], name: str) -> long {
    (asm.labmap_get(m, name)).sec
};

// Mark every names[i] some entry of `roots` points at, then close over kept
// blocks: their own references and (for code that runs into the next block)
// their successor. `falls[i]` says block i falls through to block i+1.
def shake_keep(map: [AsmLabel], refs: [[str]], falls: [bool], keep: [bool], roots: [str]) -> [bool] {
    let n = len(keep);
    for root in roots {
        let idx = namemap_get(map, root);
        if idx >= 0 { keep[idx] = true }
    }
    let work: [long] = [];
    for i in 0..n { if keep[i] { work += i } }
    let head = 0;
    while head < len(work) {
        let b = work[head];
        head++
        if len(falls) > 0 && falls[b] && b + 1 < n && !keep[b + 1] {
            keep[b + 1] = true
            work += b + 1
        }
        for ref in refs[b] {
            let idx = namemap_get(map, ref);
            if idx >= 0 && !keep[idx] {
                keep[idx] = true
                work += idx
            }
        }
    }
    keep
};

// Keep only the blocks of `text` that `root_refs` (the program's own
// references) or another kept block reaches. Output order matches input.
def shake_refs(text: str, root_refs: [str]) -> str {
    let b = bytes(text);
    let n = len(b);
    // every label starts a block; lines before the first label (directives)
    // form a head block that is always kept
    let names: [str] = [];
    let starts: [long] = [];
    let i = 0;
    let ls = 0;
    while (i < n) {
        if (b[i] == '\n') {
            let lab = label_at(text, b, ls, i);
            if (len(lab) > 0) {
                names += lab;
                starts += ls;
            } else {
                if (len(starts) == 0) {
                    names += "";
                    starts += 0;
                }
            };
            ls = i + 1;
        }
        i++;
    };
    if (ls < n) {
        let lab = label_at(text, b, ls, n);
        if (len(lab) > 0) {
            names += lab;
            starts += ls;
        } else {
            if (len(starts) == 0) {
                names += "";
                starts += 0;
            }
        };
    }
    let nb = len(starts);
    if (nb == 0) {
        text
    } else {
        // per-block references + fall-through flags
        let refs: [[str]] = [];
        let falls: [bool] = [];
        let k = 0;
        while (k < nb) {
            let lo = starts[k];
            let hi = n;
            if (k + 1 < nb) { hi = starts[k + 1]; }
            refs += [refs_range(text, b, lo, hi, [], true)];
            // A message and its length label form one data block. An
            // empty end label must never pull in the next diagnostic.
            if (names[k].starts_with("ystr_") && names[k].ends_with("_end")) {
                falls += false;
                if (k > 0 && names[k] == names[k - 1] + "_end") {
                    refs[k - 1] += names[k];
                    refs[k] += names[k - 1];
                };
            } else if (block_falls_b(text, b, lo, hi)) {
                if (is_data_line_b(text, b, lo, hi)) {
                    falls += false;
                } else {
                    falls += true;
                };
            } else {
                falls += false;
            };
            k++;
        };
        let keep: [bool] = [];
        k = 0;
        while (k < nb) {
            if (len(names[k]) == 0) {
                keep += true;
            } else {
                keep += false;
            };
            k++;
        };
        keep = shake_keep(namemap_build(names), refs, falls, keep, root_refs);
        // reassemble kept blocks (their byte ranges), in order
        let pieces: [str] = [];
        k = 0;
        while (k < nb) {
            if (keep[k]) {
                let lo = starts[k];
                let hi = n;
                if (k + 1 < nb) { hi = starts[k + 1]; }
                pieces += text[lo:hi];
            }
            k++;
        };
        join(pieces, "")
    }
};

// ── the arch prelude, shaken by blocks ──────────────────────────────────
type PBlk = { name: str, falls: bool, refs: [str], ir: [long], blob: str, txt: [str] };
type PBlocks = { blks: [PBlk], ix: [AsmLabel] };
// The kept prelude: its items (and the raw lines their IR_TEXT items index),
// every reference the kept blocks make, and the per-block [name, direct refs]
// the --gc analysis closes over.
type PShake = { ir: [long], txt: [str], refs: [str], bnames: [str], brefs: [[str]] };

def check_os_call_names(blks: [PBlk], which: str) -> [PBlk] {
    let labels: [str] = [];
    blks.foreach((e) => {
        let bk: PBlk = e;
        if (bk.name != "") { labels += bk.name; };
    });
    types.os_call_names().foreach((e) => {
        // The native loader primitives are generated only for links
        // which reference them, not stored in a target's core pack.
        let found = e.starts_with("y_os_ffi_");
        for k in 0..len(labels) {
            if (labels[k] == e) { found = true; };
        };
        if (!found) {
            eprint("error: os_call_names lists '" + e
            + "', which the arch lines do not define ("
            + (if (which == "win") { "src/y/arch/wsys.s, wproc.s, wnet.s, wcon.s" } else if (which == "kernel") { "src/y/arch/prelude.s, kernel.s" } else { "src/y/arch/prelude.s" })
            + ")\n");
            exit(1);
        };
    });
    blks
};

def arch_label_name(l: str) -> str {
    if (len(l) < 2) { "" }
    else if (l[len(l) - 1] != 58) { "" }
    else {
        let nm = l[0:len(l) - 1];
        let ok = true;
        for i in 0..len(nm) {
            let c = nm[i];
            if (c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) { } else { ok = false; };
        };
        if (ok) { nm } else { "" }
    }
};

// `lines` (one per element, labels at column 0) as blocks.
def arch_blocks(lines: [str]) -> [PBlk] {
    let starts: [long] = [];
    let names: [str] = [];
    lines.foreach((e, i) => {
        let l: str = e;
        let lab = "";
        if (len(l) > 0 && l[0] != 32) {
            let lb = bytes(l);
            lab = label_at(l, lb, 0, len(lb));
        };
        if (len(lab) > 0) {
            names += lab;
            starts += i;
        } else if (len(starts) == 0) {
            names += "";
            starts += 0;
        };
    });
    let out: [PBlk] = [];
    let nb = len(starts);
    for b in 0..nb {
        let lo = starts[b];
        let hi = len(lines);
        if (b + 1 < nb) { hi = starts[b + 1]; };
        let nm: str = names[b];
        let ir: [long] = [];
        let txt: [str] = [];
        for i in lo..hi {
            let l: str = lines[i];
            if (i == lo && nm != "" && arch_label_name(l) == nm) {
                ir = insn.ir_push(ir, insn.IR_LABEL, labels.lbl_new(nm), 0, 0, 0, 0, 0, 0);
            } else {
                let it = asm.ir_parse_line(l);
                if (len(it) > 0) {
                    ir += it;
                } else {
                    txt += l;
                    ir = insn.ir_push(ir, insn.IR_TEXT, len(txt) - 1, 0, 0, 0, 0, 0, 0);
                };
            };
        };
        out += { name: nm, falls: lines_fall(lines, lo, hi), refs: lines_refs(lines, lo, hi), ir: ir, blob: "", txt: txt };
    };
    out
};

def arch_index(blks: [PBlk]) -> PBlocks {
    let names: [str] = [];
    blks.foreach((e) => {
        let bk: PBlk = e;
        names += bk.name;
    });
    { blks: blks, ix: namemap_build(names) }
};

// `blks` with each block a substitution names replaced by the blocks of its
// lines (`subs`: [name, line, line, ...] each) -- the --gc stubs and the
// --gc=stress cycle (arch_x64.y).
def arch_blocks_sub(blks: [PBlk], subs: [[str]]) -> [PBlk] {
    let out: [PBlk] = [];
    blks.foreach((e) => {
        let bk: PBlk = e;
        let at = -1;
        subs.foreach((sb, si) => {
            if (sb[0] == bk.name) { at = si; };
        });
        if (at < 0) {
            out += bk;
        } else {
            let sl = subs[at];
            out += arch_blocks(sl[1:len(sl)]);
        };
    });
    out
};

// Every reference the lines [lo, hi) make.
def lines_refs(lines: [str], lo: long, hi: long) -> [str] {
    let out: [str] = [];
    for i in lo..hi {
        let l: str = lines[i];
        let lb = bytes(l);
        out = line_refs_b(l, lb, 0, len(lb), out, true);
    };
    out
};

// Does the block of lines [lo, hi) run into the next one? block_falls_b
// and is_data_line_b on its lines.
def lines_fall(lines: [str], lo: long, hi: long) -> bool {
    let falls = true;
    let i = hi - 1;
    let go = true;
    while (go && i >= lo) {
        let l: str = lines[i];
        let lb = bytes(l);
        let s = skip_sp(lb, 0, len(lb));
        if (s < len(lb)) {
            go = false;
            let tk = tok_at_b(l, lb, s, len(lb));
            if (tk == "ret" || tk == "jmp" || tk == "syscall") { falls = false; };
        };
        i = i - 1;
    };
    if (falls) {
        let l0: str = lines[lo];
        let b0 = bytes(l0);
        let lab = label_at(l0, b0, 0, len(b0));
        let p = skip_sp(b0, 0, len(b0));
        if (len(lab) > 0) { p = skip_sp(b0, p + 1 + len(lab), len(b0)); };
        if (p < len(b0)) {
            if (b0[p] == '.') { falls = false; }
        };
    };
    falls
};

// Keep the blocks `roots` (the kept bodies' references) or a kept block
// reaches, as shake_keep does, scanning only those.
def shake_prelude(pb: PBlocks, roots: [str]) -> PShake {
    let blks = pb.blks;
    let nb = len(blks);
    let keep: [bool] = [];
    let refs: [[str]] = [];
    let falls: [bool] = [];
    for b in blks {
        keep += b.name == "";
        refs += b.refs;
        falls += b.falls
    }
    shake_keep(pb.ix, refs, falls, keep, roots);
    let ir: [long] = [];
    let txt: [str] = [];
    let out: [str] = [];
    let knames: [str] = [];
    let krefs: [[str]] = [];
    let k = 0;
    while (k < nb) {
        if (keep[k]) {
            let bk: PBlk = blks[k];
            // the block's IR_TEXT items index its own lines: moved past the
            // lines already taken
            let base = len(txt);
            txt += bk.txt;
            let bir = bk.ir;
            if (len(bir) == 0 && len(bk.blob) > 0) { bir = unpack_body(bk.blob); };
            let at = 0;
            while (at < len(bir)) {
                let f = bir[at];
                if (f == insn.IR_TEXT) {
                    ir = insn.ir_push(ir, f, bir[at + 1] + base, 0, 0, 0, 0, 0, 0);
                } else {
                    ir = insn.ir_push(ir, f, bir[at + 1], bir[at + 2], bir[at + 3], bir[at + 4], bir[at + 5], bir[at + 6], bir[at + 7]);
                };
                at += insn.IR_W;
            };
            out += bk.refs;
            knames += bk.name;
            krefs += [bk.refs];
        };
        k++;
    };
    { ir: ir, txt: txt, refs: out, bnames: knames, brefs: krefs }
};

def prelude_with(core: [PBlk], threads: bool, mathasm: bool, regions: bool, own: bool, no_gc: bool = false) -> PBlocks {
    let out: [PBlk] = core;
    if (threads) {
        let runtime = target_info(res_target).threads;
        if (runtime == "none") { eprintln("ycc: threads are not available for --target=" + res_target); exit(1); }
        out = out + arch_set(runtime);
    };
    if (mathasm) { out = out + arch_set("math"); };
    if (regions) {
        let rs = arch_set("regions");
        // Without a collector automatic arenas must keep reclaiming even
        // after their usual 32 MiB spill threshold.
        if no_gc {
            rs = arch_blocks_sub(rs, [["y_region_spill", "y_region_spill:", "    xor %eax, %eax", "    ret"],
                ["y_region_roots", "y_region_roots:", "    ret"]]);
        };
        out = out + rs;
    };
    if own {
        let os = arch_set("own");
        if !no_gc { os = arch_blocks_sub(os, arch.arch_own_gc_subs()) }
        else if poison_enabled() { os = arch_blocks_sub(os, arch.arch_poison_subs()) }
        out = out + os
    }
    arch_index(out)
};

// The block set `which` -- "linux", "win" or "kernel" (the prelude for that
// target), "wselftest", "threads" ("wthreads" on Windows), "math", "regions" -- from the std pack when this
// compile read one (arch_pack), else built from the assembly text. Built once
// per process either way.
let arch_pack = "";
let arch_cache_names: [str] = [];
let arch_cache_sets: [[PBlk]] = [];

def arch_set(which: str) -> [PBlk] {
    let at = -1;
    let i = 0;
    while (i < len(arch_cache_names)) {
        if (arch_cache_names[i] == which) { at = i; };
        i++;
    };
    if (at >= 0) {
        arch_cache_sets[at]
    } else {
        let got = arch_unpack(arch_pack, "arch." + which);
        let blks: [PBlk] = [];
        if (got.ok) {
            blks = got.blks;
        } else {
            blks = arch_blocks(arch_lines_of(which));
            // the names are checked where a prelude is built from text, once: the
            // pack writer checks the ones the pack carries, so a compile that reads
            // the pack does not pay for it (it was names x labels on every compile)
            if (target_known(which)) { blks = check_os_call_names(blks, which); };
        };
        arch_cache_names += which;
        arch_cache_sets += [blks];
        blks
    }
};

// The lines of block set `which`, from its files on disk (arch_src): only a
// compile with no std pack, or the one writing the pack, reads them.
def arch_lines_of(which: str) -> [str] {
    let texts: [str] = [];
    arch.arch_set_files(which).foreach((f) => {
        texts += arch_src(f);
    });
    arch.arch_set_lines(which, texts)
};

// src/y/arch/<name>.s, searched like a std source (std_lib_path): in the
// working directory's checkout, then beside the compiler. None is a hard
// error: no program links without the runtime.
def arch_src(name: str) -> str {
    let cands: [str] = [];
    cands += "src/y/arch/" + name + ".s";
    let d = self_dir();
    if (len(d) > 0) {
        cands += d + "/arch/" + name + ".s";
        cands += d + "/src/y/arch/" + name + ".s";
        cands += d + "/../src/y/arch/" + name + ".s";
    };
    let out = "";
    let found = false;
    let i = 0;
    while (!found && i < len(cands)) {
        let t = (match (fs.read_text(cands[i])) { { value: v } => some(v), { error: _ } => none });
        if (!(t == none)) {
            out = unwrap(t);
            found = true;
        };
        i = i + 1;
    };
    if (!found) {
        eprint("error: the arch runtime '" + name + ".s': not in this compiler's std pack, and no src/y/arch/" + name + ".s beside it or in the working directory\n");
        exit(1);
    };
    out
};

// This target's prelude (its os_call names were checked when it was built, arch_set).
def arch_core() -> [PBlk] {
    let core: [PBlk] = [];
    if (target_is_windows()) {
        core = arch_set("win");
        // the NT syscall self-test (arch/wselftest.s), which _start calls
        core = core + arch_set("wselftest");
    } else {
        core = arch_set(res_target);
    };
    if (target_is_aarch64()) {
        // The x86-64 door to shared libraries (prelude.s): std/ui draws in software here.
        core = arch_blocks_sub(core, [["y_host_machine", "y_host_machine:", "    mov $183, %rax", "    ret"],
            ["y_os_lib_call", "y_os_lib_call:", "    mov $-38, %rax", "    ret"],
            ["y_os_lib_start", "y_os_lib_start:", "    mov $-38, %rax", "    ret"]]);
        if (!target_is_macos()) { core = a64_raw_gc_blocks(core); }
    };
    core
};

// Raw AArch64 syscall numbers need the same collector parking protocol as
// named runtime calls. Derive that wrapper from the shared runtime IR so its
// register saves and stop-the-world transitions cannot drift apart.
def a64_raw_gc_blocks(core: [PBlk]) -> [PBlk] {
    let names = ["y_gc_syscall", "ygsc_threaded", "ygsc_check", "ygsc_go", "ygsc_out"];
    let renamed: [str] = [];
    let m = asm.labmap_new(16);
    for i in 0..len(names) {
        renamed += "y_a64_raw_" + names[i];
        asm.labmap_put(m, names[i], 1, i);
    };
    let extra: [PBlk] = [];
    foreach (b in core) {
        let ent = asm.labmap_get(m, b.name);
        if (ent.sec < 0) { continue; };
        let body = b.ir;
        if (len(body) == 0) { body = unpack_body(b.blob); };
        let ir: [long] = [];
        ir += body;
        ir = ir_relabel(ir, m, renamed);
        let at = 0;
        while (at < len(ir)) {
            if (ir[at] == insn.IR_LABEL) {
                ir[at + 1] = ir_relabel_one(ir[at + 1], m, renamed);
            } else if (ir[at] == insn.F_SYSCALL) {
                ir[at] = insn.F_CALL_L;
                ir[at + 1] = lbl_new("y_a64_raw_syscall");
            };
            at += insn.IR_W;
        };
        let refs: [str] = [];
        foreach (r in b.refs) {
            let v = asm.labmap_get(m, r);
            refs += if (v.sec > 0) { renamed[v.off] } else { r };
        };
        refs += "y_a64_raw_syscall";
        extra += { name: renamed[ent.off], falls: b.falls, refs: refs, ir: ir, blob: "", txt: b.txt };
    };
    core + extra
};

// The references (a kept prelude's) that name a body not kept.
def unkept_refs(refs: [str], bmap: [AsmLabel], keep: [bool]) -> [str] {
    let out: [str] = [];
    refs.foreach((e) => {
        let idx = namemap_get(bmap, e);
        if (idx >= 0) {
            if (!(keep[idx])) { out += e; };
        };
    });
    out
};

// Body names stay fixed as pruning discovers new roots. Reuse their
// index across all passes. Each body ends independently, so none falls
// through to the next one.
def prune_bodies(index: [AsmLabel], refs: [[str]], roots: [str]) -> { refs: [str], keep: [bool] } {
    let keep: [bool] = [];
    for _ in refs { keep += false }
    shake_keep(index, refs, [], keep, roots);
    let out: [str] = [];
    for i, body in refs {
        if keep[i] { out += body }
    }
    if hard.enabled(hard.CANARY | hard.HEAP) { out += "y_os_random" }
    if hard.enabled(hard.CANARY) { out += "y_os_write" }
    { refs: out, keep }
}

let strip_assert_source = false;
def set_strip_assert_source(on: bool) -> void { strip_assert_source = on }

const UNIT_FORM = "unit ";
def rodata_intern(pieces: [str], allrod: [[str]], refs: [str]) -> { pieces: [str], dup_old: [str], dup_new: [str] } {
    let m = asm.labmap_new(len(refs) * 2 + 64);
    for ref in refs { asm.labmap_put(m, ref, 1, 0) }
    let nall = len(allrod);
    // text -> the index of the winner in `win`, plus loser pairs
    let texts = asm.labmap_new(nall * 2 + 64);
    let units: [str] = [];
    let win: [str] = [];
    let dup_old: [str] = [];
    let dup_new: [str] = [];
    for s2 in 0..nall {
        let pair = allrod[s2];
        let lbl: str = pair[0];
        if (len(pair) == 3) {
            if (asm.labmap_get(m, lbl).sec > 0) {
                // the key is the escaped text: the 8-byte length is derived
                // from it, so two blocks with one text are one block's worth
                // of bytes
                // Strip before interning, including literals from the bundled
                // std. A user string with identical bytes must remain intact.
                let shorten = strip_assert_source && lbl.ends_with("_assert");
                let text = shorten ? "assertion failed" : pair[2];
                let seen = asm.labmap_get(texts, text);
                if (seen.sec > 0) {
                    dup_old += lbl;
                    dup_new += win[seen.off];
                } else {
                    asm.labmap_put(texts, text, 1, len(win));
                    win += lbl;
                    let size = shorten ? len(text) as str : pair[1];
                    pieces += lbl + ":\n.quad " + size + "\n.string \"" + text + "\"\n";
                };
            }
        } else {
            let form: str = pair[1];
            let added = tyset_add(lbl, form);
            if (added < 0) { ty_collision(lbl, form); };
            if (added > 0 && asm.labmap_get(m, lbl).sec > 0) {
                // A descriptor's address is its type's tag. Keep one distinct
                // byte per label, and let obfuscation shuffle whole objects.
                if !form.starts_with(UNIT_FORM) { pieces += lbl + ":\n.zero 1\n" }
                else if obf.on() { pieces += lbl + ":\n.zero 9\n" }
                else { units += lbl + ":\n.zero 1\n" }
            }
        };
    };
    // A fieldless case's value is its descriptor + 8 (native.y gen_unit).
    // The preceding eight bytes must read as a null tag even when testing
    // against a payload case. Overlap these zero windows, keeping the last
    // value inside the block and every value address unique.
    if len(units) { pieces += join(units, "") + ".zero 8\n" }
    { pieces: pieces, dup_old: dup_old, dup_new: dup_new }
};

def dup_y_label(deps: [Unit], prog: Unit) -> void {
    let nu = len(deps);
    if (nu > 0) {
        let m = asm.labmap_new((nu + 1) * 2 + 16);
        for i in 0..nu + 1 {
            let u: Unit = if (i < nu) { deps[i] } else { prog };
            let labs = u.labels;
            for k in 0..len(labs) {
                let lb: str = labs[k];
                if (lb[:2] == "y_") {
                    let g = asm.labmap_get(m, lb);
                    if (g.sec > 0) {
                        let f = g.sec - 1;
                        let first: str = if (f < nu) { deps[f].name } else { prog.name };
                        eprint("error: duplicate y_ name '" + lb + "': '" + first + "' and '" + u.name + "' both define it -- a y_ name is a fixed label generated code calls by, not a name in a namespace, so only one body could be linked; rename one\n");
                        exit(1);
                    } else {
                        asm.labmap_put(m, lb, i + 1, 0);
                    };
                };
            };
        };
    };
};

// ── the --gc decision ───────────────────────────────────────────────────
def ir_has_loop(ir: [long]) -> bool {
    let lid: [long] = [];
    let lpos: [long] = [];
    let at = 0;
    while (at < len(ir)) {
        if (ir[at] == insn.IR_LABEL) {
            lid += ir[at + 1];
            lpos += at;
        };
        at += insn.IR_W;
    };
    let found = false;
    at = 0;
    while (at < len(ir)) {
        let f = ir[at];
        if (f < insn.IR_LABEL) {
            let form = insn.ir_form(f);
            if (form.mn[0:1] == "j") {
                let wp = at + 1;
                form.kinds.foreach((k) => {
                    if (k == insn.O_LBL) {
                        let t = ir[wp];
                        let i = 0;
                        while (i < len(lid)) {
                            if (lid[i] == t && lpos[i] < at) { found = true; };
                            i++;
                        };
                    };
                    wp = wp + insn.ir_kind_words(k);
                });
            };
        };
        at += insn.IR_W;
    };
    found
};

// Every label that can reach y_alloc, over kept bodies and kept prelude
// blocks: the reverse closure of y_alloc. Plain loops, not closures: a lambda
// here captures a dozen bindings, and this file is compiler source.
def gc_users(labels: [str], refs: [[str]], keep: [bool], ps: PShake) -> [str] {
    let names: [str] = [];
    let edges: [[str]] = [];
    let i = 0;
    while (i < len(labels)) {
        if (keep[i]) {
            names += labels[i];
            edges += refs[i];
        };
        i++;
    };
    let bn = ps.bnames;
    let br = ps.brefs;
    i = 0;
    while (i < len(bn)) {
        names += bn[i];
        edges += br[i];
        i++;
    };
    let rev: [[str]] = [];
    i = 0;
    while (i < len(names)) {
        let none: [str] = [];
        rev += [none];
        i++;
    };
    let ix = namemap_build(names);
    i = 0;
    while (i < len(names)) {
        let es = edges[i];
        let j = 0;
        while (j < len(es)) {
            let k = namemap_get(ix, es[j]);
            if (k >= 0) { rev[k] += names[i]; };
            j++;
        };
        i++;
    };
    // A breadth-first walk up the reverse edges from y_alloc, in the order it
    // reaches them. `seen` is by the name's index, and `out` doubles as the
    // queue (`wi` its head): a name list searched per edge was quadratic, 3.7%
    // of a self-compile.
    let out: [str] = [];
    let a0 = namemap_get(ix, "y_alloc");
    if (a0 >= 0) {
        let seen: [bool] = [];
        i = 0;
        while (i < len(names)) {
            seen += false;
            i++;
        };
        seen[a0] = true;
        out += "y_alloc";
        let wi = 0;
        while (wi < len(out)) {
            let j = namemap_get(ix, out[wi]);
            wi++;
            if (j >= 0) {
                let rs = rev[j];
                let k = 0;
                while (k < len(rs)) {
                    let m = namemap_get(ix, rs[k]);
                    if (!(seen[m])) {
                        seen[m] = true;
                        out += rs[k];
                    };
                    k++;
                };
            };
        };
    };
    out
};

// A body that calls back into itself, directly or through a cycle, and can
// reach y_alloc. Only consulted when nothing has a loop, so the walk is over
// a handful of nodes.
def gc_recursive(labels: [str], refs: [[str]], keep: [bool], users: [str]) -> bool {
    let ix = namemap_build(labels);
    let found = false;
    let i = 0;
    while (i < len(labels) && !found) {
        if (keep[i] && name_in(users, labels[i])) {
            let stack: [str] = [];
            let rs = refs[i];
            let j = 0;
            while (j < len(rs)) { stack += rs[j]; j++; };
            let seen: [str] = [];
            while (len(stack) > 0 && !found) {
                let w = stack[len(stack) - 1];
                stack = stack[0:len(stack) - 1];
                if (w == labels[i]) {
                    found = true;
                } else if (!(name_in(seen, w))) {
                    seen += w;
                    let k = namemap_get(ix, w);
                    if (k >= 0 && keep[k]) {
                        let ks = refs[k];
                        let m = 0;
                        while (m < len(ks)) { stack += ks[m]; m++; };
                    };
                };
            };
        };
        i++;
    };
    found
};

// auto (0): link the collector only when an allocation can repeat. always (1)
// and never (2) say so outright.
def gc_decide(mode: long, labels: [str], refs: [[str]], keep: [bool], all: [[long]], allblob: [str], ps: PShake, threads: bool, proven: bool, scratch: [long]) -> bool {
    if (stress_enabled()) { true }
    else if (mode == 1) { true }
    else if (mode == 2) { false }
    else if (threads) { true }
    // A back edge can reach y_alloc even when the caller reclaims every
    // allocation. Only fall back to the IR heuristic for unproved programs.
    else if proven { false }
    else {
        let users = gc_users(labels, refs, keep, ps);
        // a kept body with a loop that can reach y_alloc
        let loops = false;
        let i = 0;
        while (i < len(labels) && !loops) {
            if (keep[i] && name_in(users, labels[i])) {
                let bd = read_body(all[i], allblob[i], scratch);
                if (len(bd) > 0 && ir_has_loop(bd)) { loops = true; };
            };
            i++;
        };
        if (loops) { true } else {
            // a kept prelude block other than the allocator's own that can
            // reach y_alloc: the helpers loop, and their asm is not parsed
            let pu = false;
            let bn = ps.bnames;
            i = 0;
            while (i < len(bn) && !pu) {
                if (!(bn[i][0:7] == "y_alloc") && name_in(users, bn[i])) { pu = true; };
                i++;
            };
            if (pu) { true } else { gc_recursive(labels, refs, keep, users) }
        }
    }
};

// Compiler role: turn the program's Unit plus the linked std/package units
// into the final list of IR/text parts.
//
// Implementation note: prune first (unreachable bodies cost nothing), then
// relabel, optimize each kept body, apply obfuscation, and append the arch
// prelude/text. The order is part of the output's determinism.
def link_units(debug: bool, std: [Unit], deps: [Unit], prog: Unit, gcmode: long, seal_key: long, proven: bool) -> [LinkPart] {
    let units: [Unit] = [];
    units += std;
    units += deps;
    let nu = len(units);
    // -g: the program's files, then the linked units' -- the last linked
    // first (the order the std chunks were numbered in when they were
    // spliced into the program's text). offs[j]: what unit j's own file
    // numbers (from 1) move by.
    let files: [str] = [];
    files += prog.files;
    let offs: [long] = [];
    let k = 0;
    while (k < nu) {
        offs += 0;
        k++;
    };
    k = nu - 1;
    while (k >= 0) {
        let uk = units[k];
        offs[k] = len(files);
        files += uk.files;
        k--;
    };
    // The runtime labels the program and the packages define (every
    // runtime label starts `y_`): they replace the std units' own.
    let plabels: [str] = [];
    for ou in len(std)..nu + 1 {
        let olab: [str] = [];
        if (ou < nu) { let du = units[ou]; olab = du.labels; } else { olab = prog.labels; };
        olab.foreach((e) => {
            let pl: str = e;
            if (pl[:2] == "y_") { plabels += pl; }
        });
    };
    // Every body, with its label, its references, and the `.loc` offset
    // of its unit (-1: the program's own, numbered as they are). A body's
    // ITEMS for a unit compiled in this run (and the raw lines they index),
    // or the TEXT a pack carries, in `btext`.
    let all: [[long]] = [];
    let alltxt: [[str]] = [];
    let all_user: [bool] = [];
    // A pack unit's body, still packed (empty items); decoded in the parts
    // loop below, once the shake has said it is kept.
    let allblob: [str] = [];
    let labels: [str] = [];
    let refs: [[str]] = [];
    let fno: [long] = [];
    for j in 0..nu {
        let u = units[j];
        let f = offs[j];
        let ub = u.bodies;
        let ubl = u.blob;
        let ul = u.labels;
        let ur = u.refs;
        ul.foreach((e, b) => {
            let lb: str = e;
            let drop = false;
            if (j < len(std) && len(plabels) > 0) {
                if (lb[:2] == "y_") { drop = name_in(plabels, lb); }
            }
            if (!drop) {
                if (len(ub) > 0) {
                    all += [ub[b]];
                    allblob += "";
                } else {
                    all += [[]];
                    allblob += ubl[b];
                };
                alltxt += [u.btext[b]];
                all_user += (j >= len(std));
                labels += lb;
                refs += [ur[b]];
                fno += f;
            }
        });
    };
    let plab = prog.labels;
    let pbodies = prog.bodies;
    let prefs = prog.refs;
    for pb2 in 0..len(plab) {
        if len(pbodies) > 0 {
            all += [pbodies[pb2]];
            allblob += "";
        } else {
            all += [[]];
            allblob += prog.blob[pb2];
        }
        alltxt += [prog.btext[pb2]];
        all_user += true;
        labels += plab[pb2];
        refs += [prefs[pb2]];
        fno += -1;
    };
    // Body-level tree shaking comes first: its output is also the root
    // set for shaking the arch prelude, and the kept prelude's references
    // shake the rodata constants.
    let extra: [str] = [];
    // An `irq N def` handler has no caller in the program: the generated
    // stub (a text part the shaker never sees) is what calls it, so it is a
    // root here or its body is shaken away and the stub names nothing.
    if (target_is_kernel()) {
        res_irq_stubs.foreach((e) => {
            extra += e.label;
        });
        extra += "y_kernel_trap";
        extra += "y_kernel_pf";
        extra += "y_kernel_user_fault";
    };
    // Kernel images enter through a trampoline. Unknown roots are ignored.
    if foreign.shared {
        for entry in foreign.entries { extra += entry.body }
        extra += "y_ffi_init"
    } else { extra += "_start" }
    extra += "y_kernel_main";
    let bmap = namemap_build(labels);
    let shaken = prune_bodies(bmap, refs, extra);
    let keep = shaken.keep;
    let body_refs = shaken.refs;
    let host_libs = foreign.select_image(body_refs, res_target == "linux" && !target_is_aarch64());
    let bridge_refs: [str] = [];
    if foreign.active {
        if !(res_target in ["linux", "win"]) || obf.on() || seal_key != 0 {
            eprintln("ycc: native FFI requires Linux or Windows and is incompatible with --ob"); exit(1)
        }
        if foreign.shared {
            for i in 0..len(keep) {
                if keep[i] && all_user[i] && "y_os_exit" in refs[i] {
                    eprintln("ycc: exit() in a shared library would terminate the host; return a status instead"); exit(1)
                }
            }
        }
        if "y_spawn" in body_refs || "y_fork" in body_refs {
            eprintln("ycc: native FFI cannot use Y spawn/fork; native threads may call exported functions or callbacks"); exit(1)
        }
        if gcmode == 2 && !stress_enabled() && (foreign.outbound() || len(foreign.callbacks) > 0) {
            eprintln("ycc: native calls and callbacks require a collector (use --gc=auto)"); exit(1)
        }
        bridge_refs += ["y_gc_lock", "y_gc_stack_top"];
        if foreign.shared { bridge_refs += "y_gc_unmap" }
        if foreign.outbound() { bridge_refs += ["y_ffi_park", "y_ffi_resume", "y_ffi_roots", "y_alloc"] }
        if len(foreign.callbacks) > 0 || len(foreign.bindings) > 0 {
            bridge_refs += ["y_os_write", "y_os_exit", "y_alloc"]
        }
        for entry in foreign.entries {
            if entry.signature.contains("R") { bridge_refs += "y_alloc" }
        }
        body_refs += bridge_refs
    }
    // The target's prelude (on Windows with the NT syscall self-test, which
    // the _start prologue calls: it goes through the prelude so the shaker sees
    // what it references).
    let core_lines = arch_core();
    if host_libs {
        core_lines = arch_blocks_sub(core_lines, [
            ["y_os_lib_host", "y_os_lib_host:", "    jmp y_ffi_lib_host"],
            ["y_os_lib_call", "y_os_lib_call:", "    jmp y_ffi_lib_call"],
            ["y_os_lib_start", "y_os_lib_start:", "    mov $-38, %rax", "    ret"]])
    }
    if foreign.active && !foreign.shared {
        // An explicit exit(status) must follow the same path as falling off
        // the end of main. Let libc flush streams and the loader run its
        // destructors rather than terminating directly with a syscall.
        let status = target_is_windows() ? "%rdx" : "%rdi";
        core_lines = arch_blocks_sub(core_lines, [["y_os_exit", "y_os_exit:",
            "    mov 8(%rsp), " + status, "    jmp y_ffi_exit"]])
    }
    if foreign.outbound() { core_lines = core_lines + arch_set("ffi") }
    let thr = uses_threads(body_refs);
    let mth = uses_math(body_refs);
    let rgn = foreign.outbound() || uses_regions(body_refs);
    let own = uses_own(body_refs);
    let pb = prelude_with(core_lines, thr, mth, rgn, own);
    let ps = shake_prelude(pb, body_refs);
    // These optional sections belong only to this final x64 link. Leave
    // whole-program obfuscation and mandatory-frame builds intact.
    let policy = optim.policy_for(optim.opt_arch(), optim.goal());
    let share = policy.arch == "x86-64" && policy.goal == "size" && !target_is_kernel()
        && !obf.on() && !hard.enabled(hard.ALL_FRAMES | hard.ZERO)
    let pool = xsize.new_pool(debug)
    if share { policy.pool = some(pool) }
    let seed = share && !hard.mask
    let pairs = policy.arch == "x86-64" && policy.goal == "speed" && !foreign.active
    // These scans retain only names and decisions. Reuse the same decode
    // buffer for packed bodies during scanning and final output.
    let scratch: [long] = [];
    let reads: [str] = [];
    let initializers: [long] = [];
    all.foreach((e, ri) => {
        if (keep[ri]) {
            // Forecast repeats and record small scalar leaves before any
            // caller is emitted. Avoid expanding large bodies for the latter.
            let bd = seed || !len(e) ? read_body(e, allblob[ri], scratch) : e
            if (len(bd) > 0) {
                if cell_reads(bd, reads, policy.pool) { initializers += ri }
                if seed { outline.outline_body(bd, pool.code, pool.leaves, true) }
                if pairs && (compact_ir(bd) ? -bd[0] : len(bd)) <= 32 * insn.IR_W && labels[ri].starts_with("yfn_") {
                    let leaf = compact_ir(bd) ? expand_body(bd, scratch) : bd
                    if leaf[0] == insn.IR_LABEL && lname(leaf[1]) == labels[ri] { optim.record_leaf(leaf, policy) }
                }
            } else {
                // No blob: the refs are all that can be seen and they include
                // the stores, so this body's cells look read. Conservative on
                // purpose -- a cell dropped while a body reads it is an
                // undefined label at assembly.
                reads += refs[ri]
            };
        };
    });
    reads += ps.refs;
    let cells: [str] = [];
    units.foreach((u) => {
        cells += u.globals;
    });
    cells += prog.globals;
    let dead_cells: [str] = [];
    // Every cell against every read was 3.5% of a self-compile: past a
    // million comparisons the CELLS are indexed (there are far fewer of them
    // than reads, and an index costs a record a name) and each read marks
    // its cell. Below that the scan is cheaper than any hashing.
    if (len(cells) * len(reads) > 1000000) {
        let cix = namemap_build(cells);
        let read: [bool] = [];
        cells.foreach((cell) => { read += false; });
        reads.foreach((r) => {
            let k = namemap_get(cix, r);
            if (k >= 0) { read[k] = true; };
        });
        cells.foreach((cell) => {
            let k = namemap_get(cix, cell);
            if (k < 0 || !read[k]) { dead_cells += [cell]; };
        });
    } else {
        cells.foreach((cell) => {
            if (!name_in(reads, cell)) { dead_cells += [cell]; };
        });
    };
    if (len(dead_cells) > 0) {
        for dj in initializers {
            let bd = read_body(all[dj], allblob[dj], scratch);
            let ni = ir_drop_inits(bd, dead_cells);
            if len(ni) != len(bd) {
                // A changed body is an independent copy, not the scan buffer.
                all[dj] = ni;
                refs[dj] = ir_refs(ni);
            }
        }
        // The CELLS stay: a dead cell is one `.bss` slot, which costs no file
        // bytes, and keeping it is the conservative half of this pass.
        shaken = prune_bodies(bmap, refs, extra);
        keep = shaken.keep;
        body_refs = shaken.refs;
        body_refs += bridge_refs;
        pb = prelude_with(core_lines, thr, mth, rgn, own);
        ps = shake_prelude(pb, body_refs);
    };
    // A kept prelude block may call a Y helper (none does today): the
    // helper is kept too, and everything shaken again from there.
    let more = unkept_refs(ps.refs, bmap, keep);
    while (len(more) > 0) {
        extra += more;
        shaken = prune_bodies(bmap, refs, extra);
        keep = shaken.keep;
        body_refs = shaken.refs;
        body_refs += bridge_refs;
        if ((!thr && uses_threads(body_refs)) || (!mth && uses_math(body_refs)) || (!rgn && uses_regions(body_refs)) || (!own && uses_own(body_refs))) {
            if (uses_threads(body_refs)) { thr = true; };
            if (uses_math(body_refs)) { mth = true; };
            if (uses_regions(body_refs)) { rgn = true; };
            if uses_own(body_refs) { own = true }
            pb = prelude_with(core_lines, thr, mth, rgn, own);
        };
        ps = shake_prelude(pb, body_refs);
        more = unkept_refs(ps.refs, bmap, keep);
    };
    // --gc: when the collector cannot be needed, its three entry points become
    // stubs, so the registry, metadata arena, marker, sweeper and free lists go
    // unreachable and shake out. The allocator and heap_used() are untouched.
    // A foreign call can re-enter Y independently of any Y loop.
    // --gc=never is allowed only for nonallocating exports (checked above).
    if ((!foreign.active || gcmode == 2) && !gc_decide(gcmode, labels, refs, keep, all, allblob, ps, thr, proven, scratch)) {
        core_lines = arch_blocks_sub(core_lines, own && !poison_enabled() ? arch.arch_own_subs() : arch.arch_nogc_subs());
        pb = prelude_with(core_lines, thr, mth, rgn, own, true);
        ps = shake_prelude(pb, body_refs);
    };
    // --gc=stress: every slow-path allocation runs a cycle.
    if (stress_enabled()) {
        core_lines = arch_blocks_sub(core_lines, arch.arch_gc_stress_subs());
        pb = prelude_with(core_lines, thr, mth, rgn, own);
        ps = shake_prelude(pb, body_refs);
    };
    // Everything the kept code can reach: the kept bodies' own references
    // plus the kept prelude's. Computed before the rodata, which uses it as
    // its reachability set.
    let const_refs: [str] = [];
    const_refs += ps.refs;
    const_refs += body_refs;
    // The rodata first, because it decides the labels the bodies use: one
    // block per distinct literal text, the losers recorded.
    tyset_reset();
    let allrod: [[str]] = [];
    let gls: [str] = [];
    for ju in 0..nu {
        let u = units[ju];
        allrod += u.rodata;
        gls += u.globals;
    };
    // Which cells the kept code reads, and the drop of a dead cell's
    // initializer range, ran above -- before the prelude was shaken, because
    // the range's own references (y_alloc, and through it the collector) are
    // what the prelude's roots are built from.
    allrod += prog.rodata;
    gls += prog.globals;
    let interned = rodata_intern([], allrod, const_refs);
    let rodpieces = interned.pieces;
    if (obf.on() && len(rodpieces) > 1) {
        // Literals are addressed by label, so their order is free; shuffling
        // removes the source-order signature a reader would otherwise see.
        let ro = obf.shuffle_order(len(rodpieces));
        let sh: [str] = [];
        foreach (i in ro) { sh += rodpieces[i]; };
        rodpieces = sh;
    };
    let dup_old = interned.dup_old;
    // loser label -> index into dup_new, so a body's refs can be relabelled
    // in one probe each.
    let dupmap = asm.labmap_new(len(dup_old) * 2 + 64);
    dup_old.foreach((e, di) => {
        asm.labmap_put(dupmap, e, 1, di);
    });
    let parts: [LinkPart] = [];
    // The bytecode interpreter is x86-64 machine code; AArch64 keeps the
    // static layers and the seal, without a VM body layer.
    let vm_bc = obf.vm_on() && !target_is_windows() && !target_is_aarch64();
    if (vm_bc) { obfvm.vm_begin(obf.program_seed(), obf.diversity_high()); };
    let vm_ros: [str] = [];
    let head = arch.arch_header();
    if (debug) {
        head = file_dirs(files) + head;
    }
    parts += [part_text(head + arch.arch_text())];
    if (seal_key != 0) {
        if (target_is_windows()) {
            parts += [part_text(seal.pe_stub_text(seal_key, obf.anti_debug()))];
        } else {
            parts += [part_text(seal.stub_text(seal_key, obf.lazy_on(),
                obf.key_file(), obf.anti_debug(), obf.key_fd(),
                obf.path_key()))];
        };
    };
    // the kept prelude blocks, as items
    if (target_is_windows() && hard.enabled(hard.PIE | hard.HEAP) && "y_w_fork" in ps.bnames) {
        eprint("ycc: fork() on Windows requires fixed image addresses and an unguarded, fixed heap. Use --harden=standard,-pie or process.spawn\n");
        exit(1);
    }
    hard.set_shadow_stack(!thr && seal_key == 0 && !obf.on());
    let apis = "";
    if (target_is_windows() && hard.enabled(hard.RELRO | hard.HEAP)) { apis = protect.win_apis(ps.ir, ps.txt); }
    let pre = protect.runtime(ps.ir, ps.txt, ps.bnames, foreign.active);
    let track = foreign.shared && "y_alloc_map" in ps.bnames;
    if foreign.outbound() || track { pre = foreign_runtime(pre, track) }
    parts += [part_ir(pre, ps.txt, 0, false)];
    if (hard.mask != 0) { parts += [part_text(protect.helpers(apis, "y_alloc_map" in ps.bnames))]; }
    if foreign.active { parts += [part_text(bridge.bridge_code(track))] }
    if (target_is_kernel()) {
        // Whether some unit defines the trap handler decides whether the
        // generated stubs call it or fall back to a halt.
        let has_trap = namemap_get(bmap, "y_kernel_trap") >= 0;
        let has_pf = namemap_get(bmap, "y_kernel_pf") >= 0;
        let has_uf = namemap_get(bmap, "y_kernel_user_fault") >= 0;
        parts += [part_text(arch.kernel_irq_text(has_trap, has_pf, has_uf))];
    };
    // The bodies, kept, as parts: their items, with the `.loc` markers moved
    // to the unit's place in the program's file table. Every body is items
    // now -- a unit read from a pack came with them (pack_body).
    let bparts: [LinkPart] = [];
    let regions = hard.mask != 0 && "y_heapblk_enter" in ps.bnames;
    let body_start = len(parts);
    let targets: {str => bool} = {};
    let signatures: {str => str} = {};
    if (hard.enabled(hard.CFI) && "y_join_code" in ps.bnames) {
        targets["y_join_code"] = true;
        signatures["y_join_code"] = protect.cfi_entry("y_join_code", []);
    }
    // Keep whole-layout transforms eager. Otherwise hand the assembler
    // the original body or pack slice, not another program's worth of IR.
    let stream: BodyStream? = none;
    if !target_is_web() && !obf.on() && hard.mask == 0 && !foreign.active {
        let loader: BodyStream = { scratch, out: [], jumps: [], policy, dupmap, replacements: interned.dup_new };
        stream = some(loader)
    }
    all.foreach((e, ab) => {
        if (keep[ab]) {
            let off = max(0, fno[ab]);
            if stream != none {
                let part: LinkPart = { ir: e, txt: alltxt[ab], text: "", blob: allblob[ab], fno: off, loc: debug, stream };
                bparts += part;
                return
            }
            let kb = read_body(e, allblob[ab], scratch);
            if (len(dup_old) > 0) {
                kb = ir_relabel(kb, dupmap, interned.dup_new);
            };
            if foreign.active && labels[ab] == "_start" { kb = foreign_main(kb) }
            let opt = optim.optimize_with(kb, policy);
            if (hard.enabled(hard.CFI)) {
                protect.cfi_collect(opt, targets);
                signatures[labels[ab]] = protect.cfi_entry(labels[ab], opt);
            }
            if (obf.on() && (all_user[ab] || obf.std_on()) && !debug) {
                let done = false;
                // The bytecode VM is for the program's own helpers; a std
                // body keeps the native static pass so the runtime keeps its
                // own shape and the VM's leaf subset does not change it.
                if (vm_bc && all_user[ab]) {
                    let vf = obfvm.compile(opt, alltxt[ab], labels[ab]);
                    if (vf.ok) {
                        bparts += [part_ir(protect.instrument(vf.ir, labels[ab], regions), [], off, false)];
                        vm_ros += [vf.ro];
                        done = true;
                    };
                };
                if (!done) {
                    let ob = obf.transform(protect.instrument(opt, labels[ab], regions), alltxt[ab], labels[ab]);
                    bparts += [part_ir(ob.ir, ob.txt, off, false)];
                };
            } else {
                if (hard.mask != 0) { opt = protect.instrument(opt, labels[ab], regions); }
                bparts += [part_ir(opt, alltxt[ab], off, debug)];
            };
        }
    });
    if (obf.layout_shuffle()) {
        let order = obf.shuffle_order(len(bparts));
        let k = 0;
        while (k < len(order)) { parts += [bparts[order[k]]]; k += 1; };
    } else {
        parts += bparts;
    };
    let body_end = len(parts);
    // Streaming assembly and -S fill this buffer as they visit the body
    // parts above. Direct-only leaves never enter the indirect-call table.
    if share { parts += part_ir(pool.code, [], 0, false) }
    if (obf.on()) {
        let seqs = obf.junk_bodies();
        seqs.foreach((sq) => {
            parts += [part_ir(sq.ir, sq.txt, 0, false)];
        });
        parts += [part_text(obf.junk_bytes())];
    };
    if (vm_bc) {
        let it = obfvm.interp_text();
        if (len(it) > 0) { parts += [part_text((if (target_is_aarch64()) { ".align 4\n" } else { "" }) + it)]; };
    };
    if (seal_key != 0 && target_is_windows() && hard.enabled(hard.NX)) {
        parts += [part_text(".align 4096\ny_obf_code_end:\n")];
    }
    if (seal_key != 0 && !target_is_windows()) {
        // A page-aligned marker between code and its contiguous .rodata: the
        // lazy stub decrypts the data side eagerly (a syscall reading a
        // PROT_NONE page gets EFAULT, never SIGSEGV) and leaves only code lazy.
        parts += [part_text(if (target_is_aarch64()) { ".align 65536\ny_obf_code_end:\n" } else { ".align 4096\ny_obf_code_end:\n" })];
        parts += [part_text(seal.magic_text(seal_key))];
    };
    // The rodata, then the .bss cells: text.
    parts += [part_text(arch.arch_rodata() + (shake_refs(arch.arch_consts(), const_refs)))];
    if share { parts += part_ir(pool.data, pool.text, 0, false) }
    if foreign.active { parts += [part_text(bridge.bridge_rodata())] }
    if (hard.enabled(hard.CFI)) {
        let table = ["y_cfi_targets:\n"];
        // The runtime precedes the Y bodies. Walk final layout order so
        // the relative target offsets are sorted even after shuffling.
        if ("y_join_code" in targets) { table += signatures["y_join_code"] ?? ""; }
        for signature in foreign.bindings {
            let argc = len(split(signature, "_")) - 1;
            table += ".long y_ffi_call_" + signature + "-y_cfi_check\n.zero 4\n.quad " + (8*argc) as str + "\n"
        }
        for i in body_start..body_end {
            let b = parts[i].ir;
            if (len(b) == 0 || b[0] != insn.IR_LABEL) { continue; }
            let name = lname(b[1]);
            if (name in targets) { table += signatures[name] ?? ""; }
        }
        parts += [part_text(join(table, "") + "y_cfi_end:\n")];
    }
    if (seal_key != 0 && obf.lazy_on()) {
        // The runtime messages above stay eager; literals from here on are
        // decrypted a page at a time on first use.
        parts += [part_text(if (target_is_aarch64()) { ".align 65536\ny_obf_data_start:\n" } else { ".align 4096\ny_obf_data_start:\n" })];
    };
    if (obf.on() && len(gls) > 1) {
        let go = obf.shuffle_order(len(gls));
        let sg: [str] = [];
        foreach (i in go) { sg += gls[i]; };
        gls = sg;
    };
    parts += [part_text(join(rodpieces, ""))];
    if (len(vm_ros) > 0) { parts += [part_text(join(vm_ros, ""))]; };
    // .bss: the allocator's cells when the kept prelude still uses
    // them, then one cell per global.
    let heap_text = shake_refs(arch.arch_heap_cells(), const_refs);
    let lazy = seal_key != 0 && obf.lazy_on();
    let keyfile = seal_key != 0 && len(obf.key_file()) > 0;
    if (hard.enabled(hard.RELRO | hard.HEAP) && target_is_windows()) {
        heap_text = heap_text.replace("yw_apis:\n.zero 1024\n", "");
    }
    if (foreign.active || protect.needs_init() || len(gls) > 0 || len(heap_text) > 0 || target_is_windows() || target_is_kernel() || lazy || keyfile) {
        let gpieces: [str] = [];
        gpieces += arch.arch_bss();
        if foreign.active && !target_is_windows() { gpieces += elf.elf_loader_cells() }
        let lock = hard.enabled(hard.RELRO | hard.HEAP);
        if (lock) { gpieces += "y_roinit_lo:\n"; }
        // The kernel's own cells -- the IDT, the stack, the heap arena --
        // come first, then the allocator's and the globals'.
        if (target_is_kernel()) {
            gpieces += arch.arch_kernel_bss();
        };
        if (target_is_windows()) {
            let wl = arch.w_iat_bss_lines();
            for wj in 0..len(wl) { gpieces += wl[wj]; };
        };
        if (hard.enabled(hard.CANARY | hard.HEAP)) { gpieces += "y_stack_canary:\n.zero 8\ny_heap_secret:\n.zero 8\n"; }
        if (lock) {
            if (target_is_windows()) { gpieces += "yw_apis:\n.zero 1024\n"; }
            gpieces += ".zero 8\n.align " + hard.page() as str + "\ny_roinit_hi:\n";
        }
        if (lazy) { gpieces += seal.bss_text(); }
        else if (keyfile) { gpieces += seal.key_bss_text(); }
        gpieces += heap_text;
        if foreign.active { gpieces += bridge.bridge_data() }
        gls.foreach((e) => {
            gpieces += arch.arch_global_cell(e);
        });
        parts += [part_text(join(gpieces, ""))];
    };
    if (seal_key != 0 && !target_is_windows()) {
        // The label is the end of the sealed range. Switching back to .rodata
        // emits no bytes; .align 8 pads the last literal block to a word.
        parts += [part_text(".section .rodata\n.align 8\ny_obf_image_end:\n")];
    };
    parts
};

// The parts as assembly text, what -S prints: the items rendered back to the
// text they replace (ir_render_all), the text parts as they are.
def link_text(parts: [LinkPart]) -> str {
    let pieces: [str] = [];
    parts.foreach((p) => {
        let ir = asm.part_body(p);
        if (len(ir) > 0) {
            // the render has no newline of its own, so the line is closed here
            pieces += insn.ir_render_all(ir, p.txt, p.loc, p.fno);
            pieces += "\n";
        } else {
            // a text part already ends its lines (the arch text does; a body
            // the pack carried does not, and gets one here)
            let t = p.text;
            if (len(t) > 0 && t[len(t) - 1:] != "\n") {
                pieces += t + "\n";
            } else {
                pieces += t;
            };
        };
    });
    join(pieces, "")
};
