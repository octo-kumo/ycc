// The proof --gc=never asks for, and the default, which links the collector only
// where the proof fails. raw_cmd, so that the harness adds no flag of its own.
// Check the actual listing as well as diagnostics.
import fs;
import yt;
import yc;
import fzown;

def probe(cc: str, name: str, src: str, extra: [str], want: str, accepted: bool, process_arena: bool = false, input: str = "") -> void {
    let d = yt.tmp_dir("lifetime");
    let file = d + "/main.y";
    yt.write(file, src);
    let flags = extra.some(f => f.starts_with("--gc=")) ? extra : ["--gc=never"] + extra;
    let c = yt.raw_cmd([cc] + flags + [file, "-o", d + "/a"]);
    c.merge = true;
    let r = yt.run(c);
    if (!accepted) {
        let remedy = if (process_arena) { r.out.contains("outside the region") && !r.out.contains("--gc=") } else { r.out.contains("without --gc=never") };
        yt.check("lifetime " + name, r.code == 1 && r.out.contains("lifetime:") && remedy && !fs.exists(d + "/a"), yt.clip(r.out, 400));
    } else if (r.code != 0) {
        yt.fail("lifetime " + name, yt.clip(r.out, 400));
    } else {
        yt.write(d + "/input", input);
        let run = yc.run_bin(d + "/a", [], d + "/input", 10);
        yt.check("lifetime " + name, run.code == 0 && run.out == want, yt.clip(run.out, 400));
        let listing = yt.raw_cmd([cc] + flags + ["--emit=asm", file]);
        listing.merge = true;
        let asm = yt.run(listing);
        yt.check("lifetime " + name + " has no collector", asm.code == 0 && !asm.out.contains("y_gc_collect:"), yt.clip(asm.out, 200));
    };
    fs.remove_all(d);
};

// The default: the program runs, and has a collector only when it needs one.
def default_mode(cc: str, name: str, src: str, want: str, collector: bool, slots: bool = false) -> void {
    let d = yt.tmp_dir("lifetime");
    let file = d + "/main.y";
    yt.write(file, src);
    let c = yt.raw_cmd([cc, file, "-o", d + "/a"]);
    c.merge = true;
    let r = yt.run(c);
    let run = if (r.code == 0) { yc.run_bin(d + "/a", [], "", 10) } else { r };
    yt.check("lifetime default " + name, r.code == 0 && r.out == "" && run.code == 0 && run.out == want, yt.clip(run.out, 400));
    let asm = yt.run(yt.raw_cmd([cc, "--emit=asm", file]));
    yt.check("lifetime default " + name + (collector ? " has a collector" : " has no collector"),
        asm.code == 0 && asm.out.contains("y_gc_collect:") == collector, yt.clip(asm.out, 200));
    if slots {
        yt.check("lifetime " + name + " needs no loop arena",
            asm.code == 0 && !asm.out.contains("y_region_auto_enter"), yt.clip(asm.out, 200))
    }
    fs.remove_all(d);
};

def defaults(cc: str) -> void {
    let task = "type Task = { what: str, done: bool }; let tasks: [Task] = []; ";
    default_mode(cc, "list of records", task + "for i in 0..3 { let what = f\"task {i}\"; tasks.push({ what: what, done: false }) }; println(tasks[2].what, len(tasks))", "task 23\n", true);
    default_mode(cc, "strings with one owner", "let a: [str] = []; for i in 0..9 { a.push(i as str); if a.length > 2 { a.shift() } }; println(a)", "[7, 8]\n", false);
    default_mode(cc, "string with two owners", "let last = \"\"; let kept: [str] = []; for i in 0..3 { last = i as str; kept.push(last); println(last) }; println(kept)", "0\n1\n2\n[0, 1, 2]\n", true);
    default_mode(cc, "temporary loop", "let s=0; for i in 0..100 { let a=[i,i+1]; s += a[0]; }; println(s)", "4950\n", false, true);
    default_mode(cc, "two scalar appends", "let a:[long]=[]; for i in 0..2 { let p=[i,i+1]; a+=p[1]; a+=p[0] }; println(a)", "[1, 0, 2, 1]\n", false, true);
    default_mode(cc, "map counter", "let m:{long=>long}={}; for i in 0..5 { m[0]=(m[0] ?? 0)+1 }; println(m[0]!)", "5\n", false, true);
    default_mode(cc, "saved options", "let m:{long=>long}={}; let a:[long?]=[]; for i in 0..3 { m[0]=i; let x=m[0]; if is_some(x) { a+=x } }; println(a[0]!,a[1]!,a[2]!)", "012\n", true);
    default_mode(cc, "thread", "let t=spawn(()=>{for i in 0..3 {println([i]);}}); join(t);", "[0]\n[1]\n[2]\n", true);
};

def stream(cc: str) -> void {
    let dir = yt.tmp_dir("stream");
    let source = yc.ROOT + "/examples/toolkit-cli/count_bytes.y";
    let input = dir + "/data";
    yt.write(input, "x".repeat(20000));
    foreach (mode in ["never", "auto"]) {
        let bin = dir + "/count";
        let c = yt.raw_cmd([cc, "--no-raw", "--gc=" + mode, source, "-o", bin]);
        c.merge = true;
        let built = yt.run(c);
        if (built.code != 0) {
            yt.fail("stream builds under --gc=" + mode, built.out);
        } else {
            let run = yc.run_bin(bin, [input], "", 10);
            yt.check("stream reports the same count under --gc=" + mode, run.code == 0 && run.out == "20000\n", run.out);
            let missing = yc.run_bin(bin, [dir + "/missing"], "", 10);
            yt.check("stream reports an open failure under --gc=" + mode, missing.code == 1 && missing.out.contains("cannot open"), missing.out);
        };
    };
    fs.remove_all(dir);
};

def one(cc: str) -> void {
    for body in ["x + x", "let add = () => x + x; add()"] {
        let wrap = "def wrap<T>(x:T) -> T { " + body + " }; let s = \"\"; ";
        let loop = "for i in 0..100 { s = wrap(\"a\") }; ";
        for calls in ["let n = wrap(1); " + loop, loop + "let n = wrap(1); "] {
            probe(cc, "specialized allocation", wrap + calls + "println(s,n)", ["--gc=never"], "aa2\n", true);
            probe(cc, "specialized array allocation", wrap.replace("let s = \"\"", "let s: [str] = []") + calls.replace("\"a\"", "[\"a\"]") + "println(s,n)", ["--gc=never"], "", false)
        }
    }
    probe(cc, "std generic allocation", "import std.sort;\nlet xs=[1]; for i in 0..100 { xs=sort.by(xs,(a,b)=>a<b) }; println(xs)", ["--gc=never"], "", false);

    stream(cc);
    defaults(cc);
    let stub = yt.raw_cmd([cc, "--gc=never", "--emit=asm", yc.ROOT + "/src/y/packstub.y"]);
    stub.merge = true;
    let launcher = yt.run(stub);
    yt.check("lifetime pack launcher has no collector", launcher.code == 0 && !launcher.out.contains("y_gc_collect:"), yt.clip(launcher.out, 300));
    probe(cc, "audited assembly", "import math;\nprintln(math.sqrt(16.0)==4.0);", [], "true\n", true);
    probe(cc, "implicit bigint return survives", "def make()->bigint { let scratch=[1]; scratch[0]+41 }; println(make());", [], "42\n", true);
    probe(cc, "implicit union return survives", "type V=long|str; def make()->V { let scratch=[7]; scratch[0] }; println(make());", [], "7\n", true);
    probe(cc, "assembly return survives", "ndef zeroes(n:long)->[byte]=\"y_bytes_zero\"; def make()->[byte] { let scratch=[1]; zeroes(scratch[0]+7) }; println(make().length);", [], "8\n", true);
    let greeting = "while true {\n print(\"Name? \")\n let w = readline()\n if w == none { break }\n println(f\"Hello, {w!}!\")\n}";
    let long_line = "x".repeat(20000);
    let lines = "Ada\n\n" + long_line;
    let wanted = "Name? Hello, Ada!\nName? Hello, !\nName? Hello, " + long_line + "!\nName? ";
    probe(cc, "line input loop", greeting, [], wanted, true, false, lines);
    probe(cc, "line input source", greeting, ["--std=source"], wanted, true, false, lines);
    probe(cc, "one line", "println(readline() ?? \"missing\")", [], "Ada\n", true, false, lines);
    probe(cc, "retained lines", "let saved:[str]=[]; while true { let line=readline(); if line==none { break } saved += line! }; println(saved)", [], "[Ada, , " + long_line + "]\n", true, false, lines);
    probe(cc, "retained split lines", "let saved:[[str]]=[]; while true { let line=readline(); if line==none { break } saved += [line!] }; println(saved)", [], "", false);
    probe(cc, "decimal conversion", "import std.json;\nlet v=json.numtext(\"1.25\"); let s=0.0; for i in 0..4 { s+=json.as_float(v)!; s+=(\"0.5\" to float)! }; println(s==7.0);", [], "true\n", true);
    probe(cc, "in-place sort and queue", "let a=[3,1,2]; for i in 0..3 { a.sort((x,y)=>x-y); a.push(i); a.shift() }; println(a);", [], "[2, 3, 2]\n", true);
    probe(cc, "numeric print scratch", "for i in 0..3 { print(i); };", [], "012", true);
    probe(cc, "string membership scratch", "let s=0; for i in 0..3 { if (\"a\" in \"abcd\") {s+=1;}; }; println(s);", [], "3\n", true);
    probe(cc, "retained bigint promotion", "let kept:bigint=0; for i in 0..3 { kept=i; }; println(kept);", [], "", false);
    probe(cc, "retained union boxing", "type V=long|str; let kept:V=0; for i in 0..3 { kept=i; }; println(kept);", [], "", false);
    probe(cc, "bigint increment", "let kept=0n; for i in 0..3 { kept++; }; println(kept);", [], "", false);
    probe(cc, "push conversion", "type V=long|str; let kept:[V]=[]; for i in 0..3 { kept.push(i); }; println(kept.length);", [], "", false);
    probe(cc, "removed array scratch", "let a=[1,2,3]; for i in 0..3 { let b=a.remove(0,1); println(b.length); };", [], "1\n1\n1\n", true);
    let factory = "def make(k:long)->(long)->long { (x:long)=>x+k }; ";
    let sum = "let n=0; for i in 0..10 { let add=make(i); n+=add(10) }; println(n)";
    probe(cc, "factory returning a literal", factory + sum, [], "145\n", true);
    probe(cc, "factory returning a named closure", "def make(k:long)->(long)->long { def add(x:long)->long { x+k }; add }; " + sum, [], "145\n", true);
    let saved = "let saved:[[long]]=[]; ";
    let keep = "(x:long)=>{ saved += [x]; x }";
    probe(cc, "factory with an alternate return", saved + "def make(k:long)->(long)->long { if k>0 { return " + keep + " }; (x:long)=>x+k }; " + sum, [], "", false);
    probe(cc, "factory result reassigned", saved + factory + sum.replace("n+=add", "add=" + keep + "; n+=add"), [], "", false);
    let repeat = "def twice(f:()->long)->long { let n=0; for i in 0..2 { n+=f() }; n }; ";
    probe(cc, "callback invocation scratch", repeat + "let v=21; println(twice(()=>{ let tmp=[v;4096]; tmp[7] }))", [], "42\n", true);
    probe(cc, "loop inside callback", repeat + "println(twice(()=>{ let s=0; for i in 0..7 { let tmp=[i;4096]; s+=tmp[7] }; s }))", [], "42\n", true);
    probe(cc, "callback retaining scratch", saved + repeat + "println(twice(()=>{ let tmp=[1]; saved+=tmp; tmp[0] }))", [], "", false);
    probe(cc, "callback promotions", "let a=[1,2,3].map(def(n:bigint)->long { 1 }); println(a.length);", [], "", false);
    probe(cc, "lock callback effects", "let m=mutex(); let kept:[[long]]=[]; lock(m, ()=>{ for i in 0..3 { kept += [i]; }; }); println(kept.length);", [], "", false);
    probe(cc, "lock callback strings", "let m=mutex(); let kept:[str]=[]; lock(m, ()=>{ for i in 0..3 { kept += i as str; }; }); println(kept);", [], "[0, 1, 2]\n", true);
    probe(cc, "call arena cannot conceal loop garbage", "def work(n:long)->long { let s=[0]; for i in 0..n { s=[i]; }; s[0] }; println(work(10));", [], "", false);
    probe(cc, "string built in a loop", "def work(n:long)->long { let s=\"\"; for i in 0..n { s=s+i as str; }; s.length }; println(work(10));", [], "10\n", true);
    probe(cc, "one-shot", "let a = [1,2,3]; println(a[1]);", [], "2\n", true);
    probe(cc, "temporary loop", "let s=0; for i in 0..10000 { let a=[i,i+1]; s += a[0]; }; println(s);", [], "49995000\n", true);
    probe(cc, "scalar helper", "def size(i:long)->long { let a=[i,i+1]; a[0] }; let s=0; for i in 0..10 { s += size(i); }; println(s);", [], "45\n", true);
    let helpers = "def row(i:long)->[long] { [i,i+1] }; def put(dst:[long],v:long)->void { dst+=v }; "
        + "def add(dst:[long],i:long)->void { let a=row(i); put(dst,a[1]); dst+=i }; "
        + "def forward(dst:[long],i:long)->void { add(dst,i) }; let dst:[long]=[]; "
        + "for i in 0..3 { forward(dst,i); put(dst,row(i)[0]) }; println(dst)";
    probe(cc, "cross-scope calls", helpers, [], "[1, 0, 0, 2, 1, 1, 3, 2, 2]\n", true);
    probe(cc, "cross-scope calls auto", helpers, ["--gc=auto"], "[1, 0, 0, 2, 1, 1, 3, 2, 2]\n", true);
    probe(cc, "caller consumes result auto", "def make(i:long)->[long] { [i] }; for i in 0..3 { println(make(i)[0]) }", ["--gc=auto"], "0\n1\n2\n", true);
    probe(cc, "later use keeps argument alive", "def put(dst:[long], v:long)->void { dst+=v }; let dst:[long]=[]; let keep=[0]; for i in 0..3 { let tmp=[i]; put(dst,tmp[0]); keep=tmp }; println(keep,dst)", [], "", false);
    probe(cc, "pointer reads reassigned string", "def read()->str { let a=\"a\"; let p=&a; a+=\"b\"; *p }; let saved:[str]=[]; for i in 0..3 { saved+=read() }; println(saved)", [], "[ab, ab, ab]\n", true);
    probe(cc, "recursive caller retains result", "let kept:[[long]]=[]; def make(i:long)->[long] { [i] }; def f(n:long)->void { kept+=make(n); if n>0 { self(n-1) } }; f(3); println(kept)", [], "", false);
    probe(cc, "allocating condition", "let ticks=0; def step()->bool { ticks += 1; let s=ticks as str; s.length < 2 }; while(step()) { }; println(ticks);", [], "10\n", true);
    let find = "def pick(n:long)->[long] { for i in 0..n { if i==2 { return [i] } }; return [] }; ";
    probe(cc, "one return from loop", find + "println(pick(4));", [], "[2]\n", true);
    probe(cc, "repeated returned scratch", find + "for i in 0..4 { println(pick(i)); };", [], "[]\n[]\n[]\n[2]\n", true);
    probe(cc, "repeated retained returns", find + "let kept:[[long]]=[]; for i in 0..4 { kept+=pick(i); }; println(kept);", [], "", false);
    probe(cc, "allocating loop inside return", "def f()->[str] { while true { return { let a:[str]=[]; for i in 0..3 { a+=i as str }; a } }; return [] }; println(f());", [], "[0, 1, 2]\n", true);
    probe(cc, "allocating rows inside return", "def f()->[[long]] { while true { return { let a:[[long]]=[]; for i in 0..3 { a+=[i] }; a } }; return [] }; println(f());", [], "", false);
    probe(cc, "continue interrupts return", "def f()->[long] { let a:[[long]]=[]; for i in 0..3 { return { a+=[i]; if i<2 { continue }; a[2] } }; return [] }; println(f());", [], "", false);
    probe(cc, "scratch and escaping store", "let out:[long]=[]; let saved=[0]; for i in 0..4 { let a=[i]; saved=a; out+=a[0] }; println(saved,out);", [], "", false);
    probe(cc, "retained slice element", "let out:[[long]]=[]; let a=[1,2]; for i in 0..2 { out+=a[:i] }; println(out);", [], "", false);
    probe(cc, "retained slice bound", "let out:[long]=[]; let a=[1,2]; let saved=[0]; for i in 0..2 { out+=a[:{saved=[i]; i}] }; println(saved,out);", [], "", false);
    let read = "import std.fs;\nimport std.io;\nmatch fs.read(argv()[0]) { { value: t } => println(len(t)>0), { error: _ } => println(\"missing\") }";
    probe(cc, "file read", read, [], "true\n", true);
    probe(cc, "file read source", read, ["--std=source"], "true\n", true);
    probe(cc, "recursive scratch", "def sum(n:long)->long { let a=[n]; if(n==0){a[0]}else{a[0]+self(n-1)} }; println(sum(100));", [], "5050\n", true);
    probe(cc, "array growth", "let a:[long]=[]; for i in 0..100 { a += i; }; println(a.length);", [], "100\n", true);
    probe(cc, "pure callback", "let a=[1,2,3].map((n:long)=>n*2); println(a[2]);", [], "6\n", true);
    probe(cc, "explicit region", "let s=0; for i in 0..100 { region { let a=[i;1000]; s += a[0]; } }; println(s);", [], "4950\n", true);
    probe(cc, "return unwinds", "def pick(i:long)->long { region { let a=[i;1000]; if(i>0){return a[999];}; }; -1 }; let s=0; for i in 0..100 { s += pick(i); }; println(s);", [], "4949\n", true);
    probe(cc, "unused unsafe def", "def unused()->[long] { let a:[long]=[]; for i in 0..10 { a=a+[i]; }; a }; println(7);", [], "7\n", true);
    let leak = "let a:[str]=[]; for i in 0..3 { a += i as str; }; println(a.length);";
    probe(cc, "strings kept past the loop", leak, [], "3\n", true);
    probe(cc, "explicit never", leak, ["--gc=never"], "3\n", true);
    let rows = "let a:[[long]]=[]; for i in 0..3 { a += [i]; }; println(a.length);";
    probe(cc, "escaping loop", rows, [], "", false);
    probe(cc, "recursive result", "def nest(n:long)->[long] { if(n==0){[n]}else{self(n-1)+[n]} }; println(nest(4));", [], "", false);
    probe(cc, "heap bypass", "for i in 0..3 { region { heap { let a=[i]; println(a[0]); } } };", [], "", false);
    probe(cc, "known scalar callback", "def invoke(f:()->long)->long { f() }; println(invoke(()=>1));", [], "1\n", true);
    probe(cc, "forwarded scalar callback", "def invoke(f:()->long)->long { f() }; def forward(f:()->long)->long { invoke(f) }; println(forward(()=>7));", [], "7\n", true);
    probe(cc, "recursive callback effects", "let kept:[str]=[]; def bad()->long { heap { kept += 1 as str; }; 1 }; def invoke(n:long,f:()->long)->long { if(n>0){self(0,bad)}else{f()} }; println(invoke(1,()=>7));", [], "", false);
    probe(cc, "known callback keeps heap", "let kept:[[long]]=[]; def invoke(f:()->long)->long { f() }; for i in 0..3 {println(invoke(()=>{heap {kept += [1];};1}));};", [], "", false);
    probe(cc, "known callback keeps strings", "let kept:[str]=[]; def invoke(f:()->long)->long { f() }; for i in 0..3 {println(invoke(()=>{heap {kept += 1 as str;};1}));}; println(kept);", [], "1\n1\n1\n[1, 1, 1]\n", true);
    probe(cc, "callback alias stays conservative", "def invoke(f:()->long)->long { let g=f; g() }; println(invoke(()=>1));", [], "", false);
    probe(cc, "function accepting callbacks escapes", "def invoke(f:()->long)->long { f() }; println(invoke(()=>1)); let a=[()=>2].map(invoke); println(a[0]);", [], "", false);
    probe(cc, "compound assignment return survives", "def add(a:[long])->[long] { a += 7 }; def make()->[long] { let a:[long]=[]; add(a) }; let a=make(); for i in 0..100 {let scratch=[i;100];}; println(a[0]);", [], "7\n", true);
    probe(cc, "bigint increment return survives", "def pre()->bigint { let n=7n; ++n }; def post()->bigint { let n=7n; n++ }; let a=pre(); let b=post(); for i in 0..100 {let scratch=[i;100];}; println(a,b);", [], "87\n", true);
    probe(cc, "process arena retains pass state", "let state:[str]=[]; def work()->long { for i in 0..3 {state += i as str;}; println(state); 0 }; region {exit(work());}", [], "[0, 1, 2]\n", true);
    probe(cc, "process arena retains heap caches", "let state:[str]=[]; def work()->long { for i in 0..3 {heap {state += i as str;};}; println(state.length); 0 }; region {exit(work());}", [], "3\n", true);
    probe(cc, "process arena keeps unknown calls unsafe", "ndef unknown()->long=\"y_user_unknown\"; region {exit(unknown());}", [], "", false, true);
    probe(cc, "process arena keeps threads unsafe", "def work()->long { let t=spawn(()=>println(1)); join(t); 0 }; region {exit(work());}", [], "", false, true);
    probe(cc, "process arena checks threads with GC too", "def work()->long { let t=spawn(()=>println(1)); join(t); 0 }; region {exit(work());}", ["--gc=auto"], "", false, true);
    probe(cc, "thread fallback", "let t=spawn(()=>{for i in 0..3 {println([i]);}}); join(t);", [], "", false);
    probe(cc, "callback allocations", "let a=[1,2,3].map((n:long)=>n as str); println(a.length);", [], "", false);
    probe(cc, "closure keeps scratch", "def make()->()->long { let a=[7]; ()=>a[0] }; let a:[()->long]=[]; for i in 0..3 { a += make(); }; println(a.length);", [], "", false);
    probe(cc, "runtime replacement", "let kept:[[long]]=[]; def y_print_long(n:long)->long { heap { kept += [n]; }; 0 }; println(3);", [], "", false);

    let d = yt.tmp_dir("lifetime-import");
    yt.write(d + "/helper.y", "def work(n:long)->long { let a=[n;100]; a[0] };\nexport { work };\n");
    yt.write(d + "/main.y", "import h from \"./helper.y\";\nprintln(h.work(10));\n");
    let c = yt.raw_cmd([cc, "--gc=never", d + "/main.y", "-o", d + "/a"]);
    c.merge = true;
    let imported = yt.run(c);
    // A source import is spliced, so the scalar helper gets its own proved
    // region. The caller does not need to know its implementation.
    yt.check("lifetime source import", imported.code == 0 && yc.run_bin(d + "/a", [], "", 10).out == "10\n", yt.clip(imported.out, 300));
    yt.write(d + "/main.y", rows + " println(a);");
    foreach (flag in ["--gc=auto", "--gc=always", "--gc=stress"]) {
        let opt = yt.raw_cmd([cc, flag, d + "/main.y", "-o", d + "/a"]);
        opt.merge = true;
        let r = yt.run(opt);
        yt.check("lifetime opt-in " + flag, r.code == 0 && yc.run_bin(d + "/a", [], "", 10).out == "3\n[[0], [1], [2]]\n", yt.clip(r.out, 300));
    };
    let retained = yt.run(yt.raw_cmd([cc, "--gc=auto", "--emit=asm", d + "/main.y"]));
    yt.check("lifetime auto keeps collector for escaping data", retained.code == 0 && retained.out.contains("y_gc_collect:"), yt.clip(retained.out, 200));
    yt.write(d + "/main.y", "println(7);\n");
    let packed = yt.raw_cmd([cc, "--gc=never", "--pack", d + "/main.y", "-o", d + "/packed"]);
    packed.merge = true;
    let packed_result = yt.run(packed);
    yt.check("lifetime checked program runs packed", packed_result.code == 0 && yc.run_bin(d + "/packed", [], "", 10).out == "7\n", yt.clip(packed_result.out, 300));
    // More than 32 MiB per turn used to permanently turn automatic regions
    // off. Under a 64 MiB cap, three turns distinguish that leak from reuse.
    let cross = "def row(i:long)->[long;5000000] { [i;5000000] }; def add(out:[long],i:long)->void { let a=row(i); out+=a[4999999] }; "
        + "let out:[long]=[]; for i in 0..3 { add(out,i) }; println(out[0]+out[1]+out[2])";
    for sample in [
        { name: "calls", src: cross },
        { name: "calls auto", src: cross },
        { name: "process scratch", src: "let kept:[long]=[]; def save(i:long)->void { let a=[i;5000000]; kept+=a[4999999] }; "
            + "def work()->long { for i in 0..3 { save(i) }; println(kept[0]+kept[1]+kept[2]); 0 }; region { exit(work()); }" },
        { name: "sum", src: "let s=0; for i in 0..3 { let a=[i;5000000]; s += a[4999999]; }; println(s);" },
        { name: "append", src: "let out:[long]=[]; for i in 0..3 { let a=[i;5000000]; out += a[4999999]; }; println(out[0]+out[1]+out[2]);" }
    ] {
        yt.write(d + "/main.y", sample.src);
        let mode = sample.name == "calls auto" ? "--gc=auto" : "--gc=never";
        let large = yt.run(yt.raw_cmd([cc, mode, d + "/main.y", "-o", d + "/a"]));
        let run = yt.raw_cmd([d + "/a"]);
        run.mem_kb = 65536;
        run.merge = true;
        let result = if (large.code == 0) { yt.run(run) } else { large };
        yt.check("lifetime large automatic region remains bounded for " + sample.name, large.code == 0 && result.code == 0 && result.out == "3\n", yt.clip(result.out + result.err, 300));
    }
    fs.remove_all(d);
    package_checks(cc);
};

def project_build(cc: str, dir: str, flags: [str]) -> yt.Res {
    let c = yt.raw_cmd([cc, "build"] + flags + [dir]);
    c.merge = true;
    yt.run(c)
};

def package_checks(cc: str) -> void {
    let d = yt.tmp_dir("lifetime-package");
    fs.make_dirs(d + "/lib");
    fs.make_dirs(d + "/app");
    yt.write(d + "/lib/y.toml", "[package]\nname=\"helper\"\nlib=\"lib.y\"\n");
    yt.write(d + "/lib/lib.y", "let kept:[str]=[];\ndef touch(n:long)->long { heap { kept += n as str; }; n };\n");
    yt.write(d + "/app/y.toml", "[package]\nname=\"app\"\n[bin]\napp=\"main.y\"\n[dependencies]\nhelper={path=\"../lib\"}\n");
    yt.write(d + "/app/main.y", "import helper;\nlet s=0; for i in 0..3 { s += helper.touch(i); }; println(s);\n");
    let enabled = project_build(cc, d + "/app", ["--gc=auto"]);
    yt.check("lifetime package opt-in", enabled.code == 0 && yc.run_bin(d + "/app/build/app", [], "", 10).out == "3\n", yt.clip(enabled.out, 300));
    let checked = project_build(cc, d + "/app", ["--gc=never"]);
    yt.check("lifetime cached scalar package cannot hide heap allocations", checked.code == 1 && checked.out.contains("lifetime:"), yt.clip(checked.out, 400));
    yt.write(d + "/lib/lib.y", "def touch(n:long)->long { let a=[n;100]; a[99] };\n");
    let safe = project_build(cc, d + "/app", ["--gc=never"]);
    yt.check("lifetime package scratch proof", safe.code == 0 && yc.run_bin(d + "/app/build/app", [], "", 10).out == "3\n", yt.clip(safe.out, 400));
    let cached = project_build(cc, d + "/app", ["--gc=never"]);
    yt.check("lifetime cached package preserves proof", cached.code == 0 && !cached.out.contains("compiling helper"), yt.clip(cached.out, 300));
    // A package says that it calls its callbacks; the program counts what they do.
    yt.write(d + "/lib/lib.y", "def once(f: () -> void) { f() }\ndef each(n: long, f: (long) -> void) { for i in 0..n { f(i) } }\n"
        + "def twice(f: () -> void) { once(() => { f(); f() }) }\n"
        + "def size(n: long, by = 2) -> str { (n * by) as str }\ndef size(s: str) -> str { s + s }\n");
    let body = "import helper;\nlet s = \"\"; let kept: [[str]] = [];\n";
    yt.write(d + "/app/main.y", body + "for i in 0..50 { helper.once(() => { s = \"n\" + i as str }); helper.each(3, k => { s = s + k as str }); helper.twice(() => { s = s[1:] }) }\nprintln(s);\n");
    let quiet = project_build(cc, d + "/app", ["--gc=never"]);
    yt.check("lifetime package callbacks are the caller's", quiet.code == 0 && yc.run_bin(d + "/app/build/app", [], "", 10).out == "9012\n", yt.clip(quiet.out, 400));
    foreach (call in ["helper.each(3, k => { kept[0] = [k as str] })", "for i in 0..3 { helper.once(() => { kept[0] = [i as str] }) }",
        "for i in 0..3 { helper.twice(() => { kept[0] = [i as str] }) }", "let f = helper.once; for i in 0..3 { f(() => { s = i as str }) }"]) {
        yt.write(d + "/app/main.y", body + "kept += [\"\"];\n" + call + "\nprintln(len(kept), s);\n");
        let loud = project_build(cc, d + "/app", ["--gc=never"]);
        yt.check("lifetime package callback keeps " + call, loud.code == 1 && loud.out.contains("lifetime:"), yt.clip(loud.out, 300));
    };
    // Every overload crosses the boundary, each with its own defaults.
    yt.write(d + "/app/main.y", "import helper;\nprintln(helper.size(4), \" \", helper.size(4, by: 3), \" \", helper.size(\"ab\"));\n");
    let over = project_build(cc, d + "/app", ["--gc=never"]);
    yt.check("package exports every overload", over.code == 0 && yc.run_bin(d + "/app/build/app", [], "", 10).out == "8 12 abab\n", yt.clip(over.out, 400));
    // Initializers matter even when a package exports no function at all.
    yt.write(d + "/lib/lib.y", "let kept:[str]=[];\nfor i in 0..3 { kept += i as str; };\n");
    yt.write(d + "/app/main.y", "import helper;\nprintln(7);\n");
    let init = project_build(cc, d + "/app", ["--gc=never"]);
    yt.check("lifetime package initializer checked without exports", init.code == 1 && init.out.contains("lifetime:"), yt.clip(init.out, 400));
    fs.remove_all(d);
};

// The string fixtures once more under --gc=poison, which overwrites what is
// freed and does not hand it out again: a string freed too early shows.
def poison(cc: str) -> void {
    let d = yt.tmp_dir("poison");
    for f in ["t700_own_strings", "t701_own_runtime", "t702_closure_cells", "t703_own_borrows"] {
        let src = yc.ROOT + "/test/y/native/" + f;
        let c = yt.raw_cmd([cc, "--gc=poison", src + ".y", "-o", d + "/a"]);
        c.merge = true;
        let r = yt.run(c);
        if r.code != 0 { yt.fail("poison " + f, yt.clip(r.out, 400)); continue }
        let run = yc.run_bin(d + "/a", [], "", 20);
        yt.check("poison " + f, run.code == 0 && run.out == yt.read(src + ".expected"), yt.clip(run.out, 400))
    }
    // The mode itself: reading a freed string stops the program.
    yt.write(d + "/use.y", "ndef own_dup(s: str) -> str = \"y_own_dup\";\nndef own_free(s: str) -> long = \"y_own_free\";\n"
        + "let a = own_dup(\"hello\");\nprintln(a);\nown_free(a);\nprintln((a + \"x\").length);\n");
    let c = yt.raw_cmd([cc, "--gc=poison", d + "/use.y", "-o", d + "/a"]);
    let built = yt.run(c);
    let run = yc.run_bin(d + "/a", [], "", 20);
    yt.check("poison catches a use after free", built.code == 0 && run.code != 0 && !run.out.contains("6"), yt.clip(run.out, 200));
    fs.remove_all(d)
}

// ytest fuzz --own: 80 programs against the interpreter, always the same ones.
def own_fuzz() -> void {
    yt.check("fuzz --own: 80 programs keep and free the right strings", fzown.main(["80", "1"]) == 0, "see _check/fuzz/own-*")
}

// Force the indexed parser, including a recursive edge in each direction
// across the padding and a failed first proof requiring ownership replay.
def indexed(cc: str) -> void {
    let pad = "def padding() -> long { let xs = [" + "1,".repeat(66000) + "1]; xs[0] };\n";
    let src = "def left(n:long)->long { if n>0 { right(n-1) } else { 5 } };\n"
        + "def build(n:long)->str { let s=\"\"; for i in 0..n { s=s+i as str }; s };\n"
        + pad
        + "def right(n:long)->long { if n>0 { left(n-1) } else { 4 } };\n"
        + "def go(n)->long { let a=[n]; a[0]+left(2) };\n"
        + "println(build(4), go(3));\n";
    probe(cc, "indexed recursive bodies and ownership replay", src, ["--no-cache"], "01238\n", true);
    probe(cc, "indexed recursive escape", "let kept:[[long]]=[]; def make(i:long)->[long] { [i] };\n"
        + pad + "def visit(n:long)->void { kept+=make(n); if n>0 { self(n-1) } }; visit(3);",
        ["--no-cache"], "", false)
}

def cases() -> [yt.Case] {
    let cs = [yt.case_of("lifetime", "poison", () => poison(yc.YCC)), yt.case_excl("lifetime", "fuzz --own", own_fuzz)];
    cs += yt.case_of("lifetime", "indexed bodies", () => indexed(yc.YCC));
    for cc in yc.CHECKERS { cs += yt.case_of("lifetime", yc.rel(cc), () => one(cc)); }
    cs
};

export { cases };
