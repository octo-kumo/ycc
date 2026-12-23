// su_native.y -- test/y/native: the fixtures, compiled by the built ycc.
//
// t*.y: stdout must match t*.expected, the exit t*.exit (default 0); stdin is
//   t*.stdin when present. The compile's warnings must be exactly the file's
//   `// expect-warning: MSG` markers, each on its own line (a line drawing two
//   carries two). A `// flags: ...` line adds compiler flags; a `// scratch`
//   line runs the program in a scratch directory of its own.
// e*.y: ycc must FAIL, and its output must hold the text of EVERY
//   `// expect-error: ...` line. They compile from test/y/native itself, so a
//   message naming an imported file reads the same on every machine.
import fs;
import io;
import path;
import yt;
import yc;

let DIR = "";

// The texts after `marker` on each line, with their line numbers ("N:text").
def markers(src: str, marker: str) -> [str] {
    let r: [str] = [];
    let ln = 0;
    foreach (line in src.split("\n")) {
        ln += 1;
        let s = line;
        let i = s.index_of(marker);
        while (i >= 0) {
            s = s[i + marker.length:];
            let j = s.index_of(" " + marker);
            if (j >= 0) {
                r += ln as str + ":" + s[0:j];
                s = s[j + 1:];
                i = 0;
            } else {
                r += ln as str + ":" + s;
                i = -1;
            };
        };
    };
    r
};

def negative(file: str, base: str) {
    let wants: [str] = [];
    let flags: [str] = [];
    foreach (line in yt.read(file).split("\n")) {
        if (line.starts_with("// flags: ")) { flags += line[10:].split(" "); };
        let i = line.index_of("// expect-error: ");
        if (i >= 0) { wants += line[i + 17:]; };
    };
    if (wants.length == 0) {
        yt.fail(base, "no // expect-error: marker");
        return;
    };
    let bin = yt.tmp("bin");
    let c = yt.cmd([yc.YCC] + flags + ["-o", bin, base + ".y"]);
    c.cwd = DIR;
    c.merge = true;
    c.timeout = 120 * yt.SCALE;
    let r = yt.run(c);
    fs.remove_file(bin);
    if (r.code == 0) {
        yt.fail(base, "compilation succeeded, expected error: " + wants[0]);
        return;
    };
    foreach (w in wants) {
        if (!r.out.contains(w)) {
            yt.fail(base, "wrong error (want '" + w + "', got: " + yt.clip(r.out, 400) + ")");
            return;
        };
    };
    let more = if (wants.length > 1) { ", +" + (wants.length - 1) as str + " more" } else { "" };
    yt.pass(base + " (rejected: " + wants[0] + more + ")");
};

def positive(file: str, base: str) { positive_for(file, base, [], []); };

def positive_for(file: str, base: str, target_flags: [str], runner: [str]) -> void {
    let src = yt.read(file);
    let flags: [str] = [];
    let scratch = false;
    let memory = yc.PROG_MEM_KB;
    foreach (line in src.split("\n")) {
        if (line.starts_with("// flags: ") && flags.length == 0) {
            foreach (f in line[10:].split(" ")) {
                if (f != "") { flags += f; };
            };
        };
        if (line.starts_with("// scratch")) { scratch = true; };
        if (line.starts_with("// memory-kb: ")) { memory = yt.num(line[14:], memory); };
    };
    let bin = yt.tmp("bin");
    let r = yc.compile(yc.YCC, target_flags + flags, file, bin, 120);
    if (r.code != 0) {
        yt.fail(base, "compile failed: " + yt.clip(r.out, 200));
        fs.remove_file(bin);
        return;
    };
    if (!fs.is_file(bin)) {
        yt.fail(base, "output is not executable");
        return;
    };
    // the warnings ("LINE:COL: warning: MSG") against the markers ("LINE:MSG")
    let warns: [str] = [];
    foreach (l in yt.lines(r.out)) {
        if (l.contains(": warning: ")) { warns += l; };
    };
    let marks = markers(src, "// expect-warning: ");
    foreach (m in marks) {
        let k = m.index_of(":");
        let at = m[0:k + 1];
        let msg = m[k + 1:];
        let found = false;
        foreach (w in warns) {
            if (w.contains(msg) && w.starts_with(at)) { found = true; };
        };
        if (!found) {
            yt.fail(base, "no warning '" + msg + "' on line " + m[0:k] + " (got: " + yt.clip(join(warns, "\n"), 300) + ")");
            fs.remove_file(bin);
            return;
        };
    };
    if (warns.length != marks.length) {
        yt.fail(base, "unmarked warnings (got: " + yt.clip(join(warns, "\n"), 300) + ")");
        fs.remove_file(bin);
        return;
    };
    let stdin = DIR + "/" + base + ".stdin";
    let c = yt.cmd(runner + [bin]);
    c.stdin = if (fs.is_file(stdin)) { stdin } else { "" };
    c.merge = true;
    c.timeout = if (runner.length > 0) { 30 } else { 10 };
    c.mem_kb = memory;
    let rundir = if (scratch) { yt.tmp_dir("run") } else { "" };
    c.cwd = rundir;
    let o = yt.run(c);
    fs.remove_file(bin);
    let want_ec = yt.num(yt.read(DIR + "/" + base + ".exit").trim(), 0);
    let want = (if let { value: _v } = (fs.read_text(DIR + "/" + base + ".expected")) { some(_v) } else { none });
    // A cross arch has its own answer when the program prints YCC.arch.
    if (target_flags.length >= 2 && target_flags[0] == "--target=linux"
        && target_flags[1] == "--arch=aarch64") {
        let wa = (if let { value: _v } = (fs.read_text(DIR + "/" + base + ".expected.aarch64")) { some(_v) } else { none });
        if (wa != none) { want = wa; };
    };
    if (base == "t10_filewrite") {
        let got = yt.read(rundir + "/ynative_test.txt");
        let wf = yt.read(DIR + "/" + base + ".file");
        if (got != wf) {
            yt.fail(base, "output file mismatch (want '" + yt.clip(wf, 200) + "', got '" + yt.clip(got, 200) + "')");
            fs.remove_all(rundir);
            return;
        };
    };
    if (rundir != "") { fs.remove_all(rundir); };
    let same = want != none && want! == o.out;
    if (o.code == want_ec && same) {
        yt.pass(base);
    } else {
        yt.fail(base, "exit=" + o.code as str + " (want " + want_ec as str + "), diff: " + yt.first_diff(if (want == none) { "" } else { want! }, o.out));
    };
};

def cases() -> [yt.Case] {
    DIR = yc.ROOT + "/test/y/native";
    let filter = yt.env("YFIXTURE", "");
    let cs: [yt.Case] = [];
    foreach (f in yt.files(DIR, "t", ".y") + yt.files(DIR, "e", ".y")) {
        if (filter != "" && !f[DIR.length + 1:].contains(filter)) { continue; };
        let base = path.stem(f);
        if (base.starts_with("e")) {
            cs += yt.case_of("native", base, () => negative(f, base));
        } else {
            cs += yt.case_of("native", base, () => positive(f, base));
        };
    };
    if (filter != "" && cs.length == 0) {
        eprint("no native fixtures match '" + filter + "'");
        exit(2);
    };
    cs
};

export { DIR, cases, markers, positive_for };
