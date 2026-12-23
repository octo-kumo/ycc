// scope-coverage.y -- how much of a file the M4 index can actually resolve.
//
// How much does Stage A resolve? For every identifier token in every src/y/*.y,
// does nav.find_decl find a declaration, and what are the misses?
//
// It exists because "is Stage A good enough, or does Stage B earn its keep" is a
// question about a NUMBER, and the number nobody had was 46% -- which turned out
// to be two bugs rather than a limit. Run it over src/y:
//
//   ./ycc src/tools/lsp/test/scope-coverage.y -o /tmp/cov && /tmp/cov
//
// and it reports what share of the corpus's identifier tokens nav.find_decl
// resolves, and -- the part the decision turns on -- how many of the misses are
// names that ARE declared, in another file. Those are what Stage B closes and
// what Stage A cannot see, because Stage A reads one buffer.
//
// It imports ONLY fs/scan/scope/nav. diag reaches the whole compiler (types.y,
// native.y, parser.y, rename.y, lint.y), and a program carrying all of it sits
// at 3.1 GB of the 3.5 GB arena before this loop starts, so indexing src/y on
// top of that dies of "out of memory" -- a fact about the probe, not about
// scope.y. The builtin names come from the lightweight language schema.
import fs;
import io;
import scan from "../../../y/lsp/scan.y";
import scope from "../../../y/lsp/scope.y";
import nav from "../../../y/lsp/nav.y";

import language from "../../../y/language_schema.y";

let files = (if let { value: _v } = (fs.list_dir("src/y")) { some(_v) } else { none })!;
let total = 0;
let hit = 0;
let miss_builtin = 0;
let miss_other = 0;
let names: [str] = [];
let seen: { str => long } = {};

let i = 0;
while (i < len(files)) {
    let f = files[i];
    if (f.ends_with(".y")) {
        let src = (if let { value: _v } = (fs.read_text("src/y/" + f)) { some(_v) } else { none })!;
        let idx = scope.index_src(src, f);
        let sps = scan.scan_full(src).spans;
        let k = 0;
        while (k < len(sps)) {
            let s = sps[k];
            if (s.kind == scan.K_ident) {
                total = total + 1;
                let nm = src[s.off:s.end];
                // A declaration's own NAME resolves to itself and counts as a hit.
                // The question is what a USE reaches.
                let r = nav.find_decl(idx, nm, s.line - 1, s.col - 1);
                if is_some(r) { hit = hit + 1; }
                else {
                    let isb = false;
                    foreach (b in language.INTRINSICS) {
                        if (b == nm) { isb = true; };
                    };
                    if (isb) { miss_builtin = miss_builtin + 1; }
                    else {
                        miss_other = miss_other + 1;
                        if is_some(seen[nm]) { seen[nm] = seen[nm]! + 1; }
                        else { seen[nm] = 1; names += nm; };
                    };
                };
            };
            k = k + 1;
        };
    };
    i = i + 1;
};

// Second pass: every name declared anywhere in the corpus. A miss that IS in
// this set is one Stage A cannot see because it lives in another file -- which
// is exactly what Stage B's `rename_program_x2` over the spliced program would.
let anywhere: { str => long } = {};
let j2 = 0;
while (j2 < len(files)) {
    let f2 = files[j2];
    if (f2.ends_with(".y")) {
        let src2 = (if let { value: _v } = (fs.read_text("src/y/" + f2)) { some(_v) } else { none })!;
        let idx2 = scope.index_src(src2, f2);
        let q = 0;
        while (q < len(idx2.decls)) {
            let dn = idx2.decls[q].name;
            if is_some(anywhere[dn]) { anywhere[dn] = anywhere[dn]! + 1; }
            else { anywhere[dn] = 1; };
            q = q + 1;
        };
    };
    j2 = j2 + 1;
};

println("src/y files: " + len(files) as str);
println("heap after the corpus: " + heap_used() as str);
println("identifier tokens: " + total as str);
println("resolved by Stage A: " + hit as str + " (" + (hit * 100 / (total + 1)) as str + "%)");
println("miss, a builtin: " + miss_builtin as str);
println("miss, something else: " + miss_other as str);
println("distinct names in that last line: " + len(names) as str);
// How many of the unresolved TOKENS would Stage B close?
//
//   cross-file : the name IS declared in another src/y file. Stage B resolves
//                these because rename runs over the whole spliced program, so
//                the binding carries its file and position.
//   primitive  : a primitive type name (long, str, ...). Neither stage resolves
//                these as a declaration; they are built into the language.
//   unknown    : neither -- a name declared nowhere in the corpus.
let cross = 0;
let prim = 0;
let unknown = 0;
const PRIMS: [str] = ["long", "str", "bool", "float", "byte", "void", "int"];
let nn = 0;
while (nn < len(names)) {
    let nm2 = names[nn];
    let got2 = seen[nm2];
    if is_some(got2) {
        if is_some(anywhere[nm2]) { cross = cross + 1; }
        else {
            let isp = false;
            foreach (q2 in PRIMS) { if (q2 == nm2) { isp = true; }; };
            if (isp) { prim = prim + 1; } else { unknown = unknown + 1; };
        };
    };
    nn = nn + 1;
};
println("of the " + len(names) as str + " distinct unresolved names:");
println("  declared in another src/y file (Stage B would close): " + cross as str);
println("  a primitive type name (neither stage declares it):    " + prim as str);
println("  declared nowhere in the corpus:                       " + unknown as str);
println("--- the most frequent, biggest first ---");
let shown = 0;
while (shown < 22) {
    let best = "";
    let bestn = 0;
    foreach (nm in names) {
        let got = seen[nm];
        if is_some(got) {
            let c = got!;
            if (c > bestn) { bestn = c; best = nm; };
        };
    };
    if (best == "") { break; };
    println("  " + best + "  (" + bestn as str + ")");
    seen[best] = 0;
    shown = shown + 1;
};

