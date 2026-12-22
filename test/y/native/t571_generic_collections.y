import collections;

type Work = { priority: long, name: str };
let q: collections.Heap<Work> = collections.heap_new<Work>(
    def (a: Work, b: Work) -> bool { a.priority > b.priority });
println(collections.heap_pop<Work>(q) == none);
collections.heap_push<Work>(q, { priority: 3, name: "middle" });
collections.heap_push<Work>(q, { priority: 1, name: "last" });
collections.heap_push<Work>(q, { priority: 4, name: "first" });
collections.heap_push<Work>(q, { priority: 2, name: "almost" });
println(collections.heap_peek<Work>(q)!.name);
println(collections.heap_len<Work>(q));
while (collections.heap_len<Work>(q) > 0) { println(collections.heap_pop<Work>(q)!.name); };
println(collections.heap_peek<Work>(q) == none);

let names = ["three", "two", "one", "four"];
let sizes = collections.map<str, long>(names, def (s: str) -> long { len(s) });
let short = collections.filter<long>(sizes, def (n: long) -> bool { n < 5 });
println(collections.fold<long, str>(short, "#", def (acc: str, n: long) -> str { acc + n as str }));
println(sizes[0]);
println(collections.fold<long, long>([], 42, def (a: long, b: long) -> long { a + b }));
