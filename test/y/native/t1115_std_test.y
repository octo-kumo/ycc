// t1115_std_test.y -- std.test capabilities and worker event records.
import std.test;
import std.fs;

let passed = 0;
let failed = 0;

def check(ok: bool, name: str) {
    if (ok) {
        passed += 1;
        println("ok   " + name);
    } else {
        failed += 1;
        println("FAIL " + name);
    };
};

def read_text(path: str) -> str {
    match fs.read_text(path) {
        { value: text } => text,
        { error: _ } => ""
    }
};

def normalize_events(text: str) -> str {
    let out = "";
    for line in text.lines() {
        if line == "" { continue; };
        let f = line.split("\t");
        if f[0] == "E" {
            out += "E\t" + f[1] + "\t" + f[2] + "\t" + f[3] + "\t<ms>\n";
        } else {
            out += line + "\n";
        };
    };
    out
};

// Temporary files and directories.
let file = match test.temp_file("stdtest-", "alpha") {
    { value: p } => p,
    { error: _ } => ""
};
check(file != "" && fs.is_file(file), "temp_file creates a file");
check(read_text(file) == "alpha", "temp_file stores content");
test.temp_remove(file);
check(!fs.exists(file), "temp_remove deletes a file");

let dir = match test.temp_dir("stdtest-") {
    { value: p } => p,
    { error: _ } => ""
};
check(dir != "" && fs.is_dir(dir), "temp_dir creates a directory");
test.temp_remove(dir);
check(!fs.exists(dir), "temp_remove deletes a tree");

let seen = "";
test.with_temp_file((p) => {
    seen = p;
    check(read_text(p) == "beta", "with_temp_file provides content");
}, content: "beta");
check(seen != "" && !fs.exists(seen), "with_temp_file removes the file");

let seen_dir = "";
test.with_temp_dir((d) => {
    seen_dir = d;
    let made = fs.write_text(d + "/note.txt", "inside");
    check(made is Ok<long> && read_text(d + "/note.txt") == "inside",
    "with_temp_dir gives a writable directory");
});
check(seen_dir != "" && !fs.exists(seen_dir), "with_temp_dir removes the tree");

// Mocks and per-scope call history.
let twice = test.mock((x: long) => x * 2);
check(twice.f(3) == 6 && twice.f(4) == 8, "mock invokes its handler");
check(twice.calls == [3, 4], "mock records every argument");
twice.handler = (x: long) => x + 10;
check(twice.f(5) == 15 && twice.calls == [3, 4, 5],
    "mock handler can be replaced");
twice.reset();
check(len(twice.calls) == 0 && twice.f(6) == 16
    && twice.calls_here() == [6],
    "mock reset clears history but keeps handler");

let combine: (long, str) -> str = (n, s) => s.repeat(n);
let pair_mock = test.mock2(combine);
check(pair_mock.f(2, "ab") == "abab" && len(pair_mock.calls) == 1
    && pair_mock.calls[0].0 == 2 && pair_mock.calls[0].1 == "ab",
    "mock2 records argument pairs");
let counter = test.mock0(() => 7);
check(counter.f() == 7 && counter.f() == 7 && counter.calls == 2,
    "mock0 counts calls");
counter.reset();
check(counter.calls == 0, "mock0 reset");

let shared = test.mock((x: long) => x + 1);
let child_value = 0;
let parent_scope = "";
let child_scope = "";
let parent_here: [long] = [];
let child_here: [long] = [];
test.worker_init("");
check(test.current_scope() == "", "current_scope is empty outside a scope");
test.worker_scope("parent", () => {
    parent_scope = test.current_scope();
    let _ = shared.f(1);
    test.worker_scope("child", () => {
        child_scope = test.current_scope();
        child_value = shared.f(2);
        let _ = shared.f(20);
        child_here = shared.calls_here();
    });
    let _ = shared.f(3);
    parent_here = shared.calls_here();
});
check(parent_scope == "parent" && child_scope == "child",
    "current_scope names the innermost worker scope");
check(child_value == 3 && shared.calls == [1, 2, 20, 3],
    "mock declared in parent keeps shared child history");
check(shared.calls_in("parent") == [1, 3] && parent_here == [1, 3],
    "parent scope history excludes child calls");
check(shared.calls_in("child") == [2, 20] && child_here == [2, 20],
    "child scope history stays separate");
check(len(shared.by_scope) == 2, "mock exposes per-scope history map");
check(test.current_scope() == "", "current_scope restores after a scope");
shared.reset();
check(len(shared.calls) == 0 && len(shared.by_scope) == 0
    && len(shared.calls_in("child")) == 0,
    "mock reset clears shared and per-scope history");

let scoped0 = test.mock0(() => 5);
test.worker_scope("outer", () => {
    let _ = scoped0.f();
    test.worker_scope("inner", () => {
        let _ = scoped0.f();
        let _ = scoped0.f();
    });
    let _ = scoped0.f();
});
check(scoped0.calls == 4 && scoped0.calls_in("outer") == 2
    && scoped0.calls_in("inner") == 2 && scoped0.calls_here() == 0,
    "mock0 counts shared and per-scope calls");
scoped0.reset();
check(scoped0.calls == 0 && scoped0.calls_in("outer") == 0,
    "mock0 reset clears per-scope history");

let scoped_pair = test.mock2(combine);
test.worker_scope("pair", () => {
    let _ = scoped_pair.f(3, "xy");
});
check(scoped_pair.calls_here().length == 0
    && scoped_pair.calls_in("pair").length == 1
    && scoped_pair.calls_in("pair")[0].0 == 3
    && scoped_pair.calls_in("pair")[0].1 == "xy",
    "mock2 records history per scope");

// A failure inside with_temp_file unwinds the scope after cleanup.
let failed_file = "";
test.worker_scope("temp_fail", () => {
    test.with_temp_file((p) => {
        failed_file = p;
        check(fs.is_file(p), "temp file exists before scope failure");
        test.fail("stop here");
    });
});
check(failed_file != "" && !fs.exists(failed_file),
    "with_temp_file removes the file when the scope fails");

// Assertion diffs.
check(test.worker_diff("7", "7") == "\n  got 7, expected 7",
    "worker_diff shows equal values for !=");
check(test.worker_diff("7", "8") == "\n  got 7, expected 8",
    "worker_diff shows both values");
check(test.worker_diff("a\nfoo\nc", "a\nbar\nc")
    == "\n  got foo, expected bar\n  first differs on line 2",
    "worker_diff shows the differing line");
let diff_long = test.worker_diff("a".repeat(300) + "x", "a".repeat(300) + "y");
check(diff_long.starts_with("\n  got ...") && diff_long.contains("first differs at byte 300"),
    "worker_diff bounds long values and reports the byte");

// Worker records: nested scopes, counts, hits, failure, skip and done.
let events = match test.temp_file("events-") {
    { value: p } => p,
    { error: _ } => ""
};
let after_fail = false;
let after_skip = false;
let fail_cleanup = false;
let skip_cleanup = false;
test.worker_init(events);
test.worker_scope("root", () => {
    test.worker_scope("child", () => {
        test.worker_check();
        test.worker_hit("a.y:1:1");
        test.worker_hit("a.y:1:1");
    });
    test.worker_check();
    test.worker_check();
    test.worker_hit("b.y:2:2");
});
test.worker_scope("failed", () => {
    defer { fail_cleanup = true; }
    test.worker_check();
    test.fail("bad \"quote\"\nline");
    after_fail = true;
});
test.worker_scope("skipped", () => {
    defer { skip_cleanup = true; }
    test.worker_check();
    test.skip("not \"here\"");
    after_skip = true;
});
test.worker_scope("cleanup_fail", () => {
    defer { test.worker_failure("cleanup"); }
    test.fail("original");
});
test.worker_done();
check(fail_cleanup && !after_fail, "fail unwinds scope after cleanup");
check(skip_cleanup && !after_skip, "skip unwinds scope after cleanup");
let raw = read_text(events);
println("--events--");
print(normalize_events(raw));
println("--end--");
test.temp_remove(events);

println(passed, " passed, ", failed, " failed");
exit(failed == 0 ? 0 : 1);
