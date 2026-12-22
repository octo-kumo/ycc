// Shared iteration lowering must preserve evaluation order and early exits.
def main() -> long {
    let trace: [long] = [];
    def receiver() -> [long] { trace += 1; [1, 2, 3] };
    def mapper() -> (long)->long {
        trace += 2;
        let bias = 10;
        (x: long) => x + bias
    };
    println(receiver().map(mapper()));
    println(trace);
    let calls = 0;
    let xs = [1, 2, 3];
    println(xs.all((x) => { calls++; x < 2 }));
    println(calls);
    calls = 0;
    println(xs.some((x) => { calls++; x == 2 }));
    println(calls);
    calls = 0;
    println(xs.find((x) => { calls++; x == 2 }));
    println(calls);
    let empty: [long] = [];
    println(empty.reduce((a, b) => a + b, 99));
    println(empty.find((x) => true));
    println(empty.filter((x) => true));
    let bytes: [byte] = [1, 2, 3];
    println(bytes.filter((x, i) => i != 1));
    println([bytes, bytes].flat());
    println(["a", "bb", "ccc"].index("bb"));
    let rs = [{n: 1}, {n: 2}];
    println(rs.index(rs[1]));
    println(rs.index({n: 2}));
    let seed = [0];
    let result = xs.reduce((acc, x) => { acc += x; acc }, seed);
    println(result);
    println(seed);
    0
};
exit(main());
