// v2bug_101: void-tail noalloc pop/shift/peek
def pd(xs: [long]) noalloc -> void { xs.pop(); }
def ps(xs: [long]) noalloc -> void { xs.shift(); }
def pk(xs: [long]) noalloc -> void { xs.peek(); }
def pif(xs: [long], b: bool) noalloc -> void { if (b) { xs.pop(); } else { xs.shift(); } }

let a = [1, 2, 3, 4, 5, 6];
pd(a);
ps(a);
pk(a);
pif(a, true);
println(len(a));

// v2bug_105: string-set and long-set remove + re-add across resize boundary
let ss: {str} = set{};
for i in 0..32 { ss.add("k" + i as str); };
ss.remove("k0");
ss.add("k32");
println(len(ss), " ", ss.has("k0"), " ", ss.has("k1"), " ", ss.has("k32"));

let ls: {long} = set{};
for i in 1..33 { ls.add(i); };
ls.remove(1);
ls.add(33);
println(len(ls), " ", ls.has(0), " ", ls.has(1), " ", ls.has(2), " ", ls.has(33));
