// Lowered methods evaluate operands once and keep stable array aliases.
def main() -> long {
    let trace: [long] = [];
    let a = [10, 20, 30, 40];
    let alias = a;
    def receiver() -> [long] { trace += 1; a };
    def index() -> long { trace += 2; 1 };
    def count() -> long { trace += 3; 2 };
    println(receiver().remove(index(), count()));
    println(trace);
    println(alias);
    println(a.remove(len(a), 0));
    println(a.remove(0, 0));
    println(a);
    let empty: [long] = [];
    println(empty.remove(0, 0));
    let bytes: [byte] = [10, 20, 30, 40];
    let ba = bytes;
    println(bytes.shift()!);
    println(bytes.remove(1));
    println(bytes.pop()!);
    println(ba);
    println(bytes.unshift(99));
    println(bytes.push(88));
    println(ba);
    let xs = [1];
    let seen: [long] = [];
    xs.foreach((x) => {
        seen += x;
        if (x < 24) { xs += x + 1; };
    });
    println(len(seen));
    println(seen[23]);
    let calls = 0;
    println([1, 2, 3].map((x) => { calls++; return [x, calls]; }));
    println(calls);
    let rs = [{key: 2, id: 1}, {key: 1, id: 2}, {key: 2, id: 3}];
    let sorted = rs.sorted((x, y) => x.key - y.key);
    println(sorted.map((x) => x.id));
    println(rs.map((x) => x.id));
    let captured = 1;
    let compare = (x: long, y: long) => { captured++; x - y };
    println([3, 2, 1].sorted(compare));
    println(captured);
    0
};
exit(main());
