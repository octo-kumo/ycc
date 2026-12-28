import fs;

// Bootstrap-specific checks for implicit concatenation and nested appends.
def greet(who: str, punctuation: str = "!") -> str { "hello " + who + punctuation };
println(greet("Y"));
println("label_" + 42 + "_" + 7);
let rows: [[long]] = [];
let one: [long] = [];
rows += one;
rows[0] += 9;
let two: [long] = [3, 4];
rows += two;
rows += [[5]];
println(rows.length, rows[0][0], rows[1][1], rows[2][0]);
let data: [byte; 8] = [0; 8];
let result = syscall(22, &data[0]);
println(result == 0);
if (result == 0) {
    let r = data[0] | (data[1] << 8) | (data[2] << 16) | (data[3] << 24);
    let w = data[4] | (data[5] << 8) | (data[6] << 16) | (data[7] << 24);
    let reader = fs.from_fd(r);
    println(fs.close(reader) is Ok<void>);
    println(fs.close(reader) is Ok<void>);
    syscall(3, w);
};
let words: [[byte]] = [bytes("one"), bytes("two")];
foreach (word in words) { syscall(1, 1, &word[0], len(word)); println("|"); };

// Generated I/O calls return a payload-free success or a typed error.
println(fs.make_dirs(".") is Ok<void>);
if let { error: e } = fs.remove_file("") { println(e.operation); };
