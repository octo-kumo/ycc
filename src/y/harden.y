// Hosted hardening policy. Keep the feature order stable for package keys.
const NX = 1;
const PIE = 2;
const RELRO = 4;
const CLASH = 8;
const CANARY = 16;
const CET = 32;
const NO_SEH = 64;
const CFI = 128;
const ZERO = 256;
const HEAP = 512;
const OVERFLOW = 1024;
const MDWE = 2048;
const NO_RAW = 4096;
const NODUMP = 8192;
const ALL_FRAMES = 16384;
const FEATURES = ["nx", "pie", "relro", "clash", "canary", "cet", "no-seh",
    "cfi", "zero", "heap", "overflow", "mdwe", "no-raw", "nodump", "canary=all"];
let mask = 0;
def enabled(bit: long) -> bool { (mask & bit) != 0 };
def select(bits: long) -> void { mask = bits; };

def parse(spec: str) -> long {
    if (len(spec) == 0 || spec.starts_with(",") || spec.ends_with(",") || spec.contains(",,")) {
        eprint("ycc: --harden requires a non-empty feature at each position\n");
        exit(1);
    }
    let bits = 0;
    for word in spec.split(",") {
        if (word == "none") { bits = 0; continue; }
        if (word == "standard" || word == "strict") {
            bits = NX | PIE | RELRO | CLASH | CANARY | CET | NO_SEH;
            if (word == "strict") {
                bits |= CFI | ZERO | HEAP | OVERFLOW | NO_RAW;
                if (!target_is_windows()) { bits |= MDWE; }
            }
            continue;
        }
        let remove = word.starts_with("-");
        let name = remove ? word[1:] : word;
        let bit = 0;
        for i in 0..len(FEATURES) { if (FEATURES[i] == name) { bit = 1 << i; } }
        if (bit == 0) { eprint("ycc: unknown --harden feature '" + word + "'\n"); exit(1); }
        if (bit == CANARY) { bits &= ~ALL_FRAMES; }
        if (remove) { bits &= ~bit; }
        else {
            bits |= bit;
            if (bit == ALL_FRAMES) { bits |= CANARY; }
            if (bit == NX && target_is_windows()) { bits |= NO_SEH; }
        }
    }
    bits
};

def validate(ob: bool) -> void {
    if (mask != 0 && (target_is_web() || target_is_kernel() || target_is_macos())) {
        eprint("ycc: --harden requires a hosted Linux or Windows target\n"); exit(1);
    }
    if (target_is_windows() && enabled(MDWE | NODUMP)) {
        eprint("ycc: --harden=mdwe and nodump require Linux\n"); exit(1);
    }
    if (ob && enabled(MDWE)) {
        eprint("ycc: --harden=mdwe conflicts with --ob (use -mdwe)\n"); exit(1);
    }
};

let shadow_stack = false;
def set_shadow_stack(clean: bool) -> void { shadow_stack = clean; };

def page() -> long { target_is_aarch64() ? 65536 : 4096 };
def ro_offset(size: long) -> long {
    if (!enabled(NX)) { return size; }
    let p = page();
    (size + p - 1) & -p
};

