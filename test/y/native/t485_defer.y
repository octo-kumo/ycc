defer println("last");

def blocks(early: bool) -> long {
    let x = 1;
    defer { println("outer ", x); };
    defer { x += 10; };
    let y = {
        defer { println("inner ", x); };
        defer { x += 1; };
        x = 2;
        if (early) { return x; };
        defer println("late");
        x
    };
    println("after ", y, " ", x);
    x
}
println("normal ", blocks(false));
println("early ", blocks(true));

// A frame with cleanup left to run cannot be recycled as a tail call.
def count(n: long) -> long {
    defer println("return ", n);
    if (n == 0) { 42 }
    else if (n == 1) { return self(n - 1); }
    else { self(n - 1) }
}
println(count(2));

for i in 0..3 {
    defer println("turn ", i);
    for j in 0..2 {
        defer println("pair ", i, " ", j);
        if (i == 0) { continue i; };
        if (i == 2) { break i; };
        if (j == 0) { continue; };
        break;
    };
    println("body ", i);
}

// The region and heap are still live when their actions run.
def exit_region() -> long {
    defer println("outside");
    region {
        let a = [4, 9];
        defer println("region ", a[1]);
        heap {
            defer println("heap ", a[0]);
            return a[0] + a[1];
        }
    }
    0
}
println(exit_region());

def inside() -> void {
    defer {
        defer println("nested");
        def inner() -> long { defer println("local"); return 7; };
        for a in 0..2 {
            for b in 0..2 { println(inner(), " ", a, " ", b); break a; }
        }
    }
    for x in 0..1 { if (x == 0) { return; }; }
}
inside();
