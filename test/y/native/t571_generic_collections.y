import collections;

type Work = { priority: long, name: str };
let q: collections.Heap<Work> = new collections.Heap<Work>(
    def (a: Work, b: Work) -> bool { a.priority > b.priority });
println(q.pop() == none);
q.push({ priority: 3, name: "middle" });
q.push({ priority: 1, name: "last" });
q.push({ priority: 4, name: "first" });
q.push({ priority: 2, name: "almost" });
println(q.peek()!.name);
println(q.len());
while (q.len() > 0) { println(q.pop()!.name); };
println(q.peek() == none);

let names = ["three", "two", "one", "four"];
let sizes = collections.map<str, long>(names, def (s: str) -> long { len(s) });
let short = collections.filter<long>(sizes, def (n: long) -> bool { n < 5 });
println(collections.fold<long, str>(short, "#", def (acc: str, n: long) -> str { acc + n as str }));
println(sizes[0]);
println(collections.fold<long, long>([], 42, def (a: long, b: long) -> long { a + b }));
