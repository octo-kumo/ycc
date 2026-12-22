// Build inputs shared by the command-line driver and editor diagnostics.
import hostos from "./host_linux.y";
import wintgt from "./target.y";
import nativelib from "./native.y";
import meta from "./meta.y";

// One -D or -U, in command-line order (S15 precedence: manifest, then these).
type Define = { name: str, value: str, on: bool };
// The final defines, sorted by name, with values aligned to it.
type Defs = { names: [str], values: [str] };
type DefinePair = { name: str, value: str };

// The final defines: the manifest's NAME=VALUE pairs, then the command line in
// order (a later -D wins; -U removes), sorted by name (S15).
def defs_pair(p: str) -> DefinePair {
    let eq = index_of(p, "=");
    if (eq < 0) { { name: p, value: "" } }
    else { { name: p[:eq], value: p[eq + 1:] } }
};

def defs_put(names: [str], values: [str], n: str, v: str) -> void {
    let i = 0;
    let hit = false;
    while (i < len(names)) {
        if (names[i] == n) { values[i] = v; hit = true; };
        i++;
    };
    if (!hit) { names += n; values += v; };
};

def defs_drop(names: [str], values: [str], n: str) -> Defs {
    let on: [str] = [];
    let ov: [str] = [];
    for i in 0..len(names) {
        if (names[i] != n) { on += names[i]; ov += values[i]; };
    };
    { names: on, values: ov }
};

def defs_resolve(base: [str], ops: [Define]) -> Defs {
    let names: [str] = [];
    let vals: [str] = [];
    base.foreach((p) => {
        let q = defs_pair(p);
        defs_put(names, vals, q.name, q.value);
    });
    ops.foreach((d) => {
        if (d.on) {
            defs_put(names, vals, d.name, d.value);
        } else {
            let r = defs_drop(names, vals, d.name);
            names = r.names;
            vals = r.values;
        };
    });
    let sn: [str] = [];
    let sv: [str] = [];
    for i in 0..len(names) {
        let j = len(sn);
        sn += "";
        sv += "";
        while (j > 0 && names[i] < sn[j - 1]) {
            sn[j] = sn[j - 1];
            sv[j] = sv[j - 1];
            j--;
        };
        sn[j] = names[i];
        sv[j] = vals[i];
    };
    { names: sn, values: sv }
};

// Hand the meta pass the build a generator sees. Called before every resolve
// (the driver, or a build child); the text itself is meta.y's, so the escaping
// lives in one place.
def meta_build_text(root: str, out: str, ds: Defs, debug: bool) -> str {
    let gcv = "never";
    if (nativelib.gc_mode == 0) { gcv = "auto"; }
    else if (nativelib.gc_mode == 1) { gcv = "always"; };
    meta.mg_build_text(res_target, meta.mg_target_os(res_target),
        meta.mg_target_arch(res_target, res_arch), wintgt.target_info(res_target).format,
        hostos.name(), debug, gcv, root, out, ds.names, ds.values)
};

def set_meta_build(root: str, out: str, ds: Defs, debug: bool) -> void {
    meta.mg_build(meta_build_text(root, out, ds, debug));
};

def pick_gc(mode: str) -> void {
    if (mode != "auto" && mode != "always" && mode != "never" && mode != "stress" && mode != "poison") {
        eprint("ycc: --gc wants never, auto, always, stress or poison, got '" + mode + "'\n");
        exit(1);
    };
    nativelib.set_gc_stress(mode == "stress");
    nativelib.set_gc_poison(mode == "poison");
    nativelib.set_gc_mode(if (mode == "auto") { 0 } else if (mode == "always") { 1 } else { 2 });
};

export { Define, Defs, defs_resolve, set_meta_build, meta_build_text, pick_gc };
