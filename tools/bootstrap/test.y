// Compare the hosted C subset with native Y, optionally driving a freshly
// generated compiler through a successful build and rejection diagnostics.
import std.fs;
import std.path;
import std.process;

const NATIVE_CASES = ["t01_arith", "t02_recursion", "t03_while", "t05_cmp_bool", "t26_closures",
    "t54_capture_cells", "t39_incdec_opassign", "t11_array", "t21_records"];

def fixture_run(cmd: [str], checked = true) -> Result<process.Output, str> {
    let run = process.command("timeout", "120" :: cmd)
    let result = try run.capture(b"", 4 * 1024 * 1024) catch e => { fail cmd[0] + f": {e.operation} {e.code}" }
    let status = result.status
    if status.signal || status.code == 124 || (checked && status.code != 0) {
        fail join(cmd, " ") + f": exit {status.code}, signal {status.signal}\n" + from_bytes(result.stdout) + from_bytes(result.stderr)
    }
    result
}

def compare_fixture(work: str, source: str) -> Result<void, str> {
    let hosted = work + "/hosted"
    let native = work + "/native"
    try fixture_run(["./ynew", "--gc=auto", "-o", native, source])
    let expected = try fixture_run([native], false)
    let actual = try fixture_run([hosted], false)
    if actual.status.code != expected.status.code || actual.stdout != expected.stdout {
        fail source + f": expected exit {expected.status.code}, {expected.stdout}; got {actual.status.code}, {actual.stdout}"
    }
    println("PASS ", path.stem(source))
}

def run_fixtures(bootstrap: str) -> Result<void, str> {
    let temp = try fixture_run(["mktemp", "-d", "-t", "ycc-cgen-test.XXXXXXXX"])
    let work = from_bytes(temp.stdout).trim_end()
    defer fs.remove_all(work)
    let cases = NATIVE_CASES.map(name => "test/y/native/" + name + ".y")
    let dir = "tools/bootstrap/fixtures"
    let files = try fs.list_dir(dir) catch e => { fail dir + f": {e.operation} {e.code}" }
    for name in files { if name.ends_with(".y") { cases += dir + "/" + name } }
    // capture starts reader threads. Run the single-threaded compiler
    // in its own process so it can use scratch regions between passes.
    let generator = work + "/generate"
    try fixture_run(["./ynew", "-o", generator, "tools/bootstrap/generate.y"])
    let hosted = work + "/hosted"
    for source in cases {
        let generated = work + "/generated.c"
        try fixture_run([generator, source, "-o", generated])
        try fixture_run(["gcc", "-std=gnu99", "-O0", "-Itools/bootstrap", "-Isrc/c", generated,
            "src/c/yv.c", "src/c/host.c", "-lm", "-o", hosted])
        try compare_fixture(work, source)
    }
    if !bootstrap { return }
    let hello = "test/y/examples/helloworld.y"
    try fixture_run([bootstrap, "--gc=auto", "-o", hosted, hello])
    try compare_fixture(work, hello)
    // The packer publishes via create_new(..., 0o755) + rename. It must
    // preserve the explicit mode in the hosted compiler as well.
    try fixture_run([bootstrap, "--pack", "--gc=auto", "-o", hosted, hello])
    try compare_fixture(work, hello)
    let codec = "test/y/native/t1142_json_shared.y"
    try fixture_run([bootstrap, "--gc=auto", "-o", hosted, codec])
    try compare_fixture(work, codec)
    let fixtures = try fs.list_dir("test/y/native") catch e => { fail "test/y/native: " + f"{e.operation} {e.code}" }
    for name in fixtures {
        if !name.starts_with("e") || !("_bootstrap_" in name) || !name.ends_with(".y") { continue }
        let cmd = ["-o", work + "/rejected", "test/y/native/" + name]
        let expected = try fixture_run("./ynew" :: cmd, false)
        let actual = try fixture_run(bootstrap :: cmd, false)
        if expected.status.code != 1 || actual.status.code != 1 || actual.stdout != expected.stdout || actual.stderr != expected.stderr {
            fail name + f": expected {expected.status.code}: {from_bytes(expected.stderr)}; got {actual.status.code}: {from_bytes(actual.stderr)}"
        }
        println("PASS generated compiler rejects ", name)
    }
}

let opts = argv()[1:]
if len(opts) && (len(opts) != 2 || opts[0] != "--bootstrap") {
    eprintln("usage: test.y [--bootstrap COMPILER]"); exit(2)
}
if let { error: reason } = run_fixtures(len(opts) ? opts[1] : "") { eprintln(reason); exit(1) }
