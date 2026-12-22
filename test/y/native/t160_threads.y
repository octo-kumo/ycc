// Threads and processes (CHOICES_MADE.md 33): spawn { } runs a block on
// a thread of its own, its value -- `join t`, or t() -- once it ends; a
// mutex guards what threads share (lock m { }, try_lock m { }); a
// semaphore counts (post s; wait s;); fork { } runs a block in a child
// process, wait_pid its exit code. Each thread allocates from a heap of
// its own.
def work(n: long) -> long {
    let i = 0;
    let sum = 0;
    while (i < n) {
        sum = sum + i;
        i = i + 1;
    };
    sum
};
let t1 = spawn { work(1000) };
let t2 = spawn { work(2000) };
println(join t1, " ", join t2, " ", t1());

let counter = 0;
let m = mutex();
let ts: [() -> long] = [];
let k = 0;
while (k < 4) {
    ts += spawn {
        let i = 0;
        while (i < 10000) {
            lock m { counter = counter + 1; };
            i = i + 1;
        };
        0
    };
    k = k + 1;
};
foreach (t in ts) { join t; };
println(counter);

let items: [long] = [];
let full = sem(0);
let guard = mutex();
let producer = spawn {
    let i = 0;
    while (i < 5) {
        lock guard { items += i * i; };
        post full;
        i = i + 1;
    };
    0
};
let j = 0;
while (j < 5) {
    wait full;
    j = j + 1;
};
join producer;
println(items);

let tl = mutex();
let r = lock tl {
    let probe = spawn { try_lock tl { 1 } };
    join probe
};
println(r, " ", try_lock tl { 2 });

let pid = fork { exit(7); };
println(wait_pid(pid));
let pid2 = fork { println("in child"); };
println(wait_pid(pid2), " ", wait_pid(99999999));
let strs = spawn { let acc = ""; let i = 0; while (i < 1000) { acc += "ab"; i = i + 1; }; acc };
println(len(join strs));

// mutex and sem are types: fields, parameters and arrays hold them.
type Account = {guard: mutex, balance: long};
def deposit(a: Account, n: long) -> void {
    lock a.guard { a.balance = a.balance + n; };
}
let acct: Account = {guard: mutex(), balance: 0};
let done = sem(0);
let sems: [sem] = [done];
let ds: [() -> long] = [];
let q = 0;
while (q < 3) {
    ds += spawn { deposit(acct, 10); post sems[0]; 0 };
    q = q + 1;
};
let w = 0;
while (w < 3) { wait done; w = w + 1; };
foreach (t in ds) { join t; };
println(acct.balance);
let quiet = spawn { println("void thread"); };
join quiet;

// A finished thread's unused heap goes to the thread that joins it, for
// its next spawn: a thousand threads in a row, then eight threads each
// spawning a hundred at once, stay far below the memory cap (a chunk of
// 4 MB each would not).
let chars = 0;
for n in 0..1000 {
    let t = spawn { let s = "t" + n as str; len(s) };
    chars = chars + join t;
};
println(chars);
let outer: [() -> long] = [];
for w in 0..8 {
    outer += spawn {
        let mine = 0;
        for k in 0..100 {
            let t = spawn { let a: [long] = []; a += k * w; a += 1; len(a) };
            mine = mine + join t;
        };
        mine
    };
};
let all = 0;
foreach (t in outer) { all = all + join t; };
println(all);

// The forms are calls: join(t), lock(m, f), post(s) and wait(s) spell the
// same things, and the words stay names: a def or a variable of the
// program called like one wins.
let ct = spawn { 41 };
let cm = mutex();
let cs = sem(0);
post(cs);
wait(cs);
println(join(ct) + lock(cm, def () -> long { 1 }));
def shadowed() -> str {
    def wait(x: long) -> long { x * 2 }
    let lock = 3;
    wait(lock) as str + " " + (lock + 1) as str
}
println(shadowed());
