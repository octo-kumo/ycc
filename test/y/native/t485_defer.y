defer print("last");

def blocks(early: bool) -> long {
    let x = 1;
    defer { print("outer ", x); };
    defer { x += 10; };
    let y = {
        defer { print("inner ", x); };
        defer { x += 1; };
        x = 2;
        if (early) { return x; };
        defer print("late");
        x
    };
    print("after ", y, " ", x);
    x
}
print("normal ", blocks(false));
print("early ", blocks(true));

// A frame with cleanup left to run cannot be recycled as a tail call.
def count(n: long) -> long {
    defer print("return ", n);
    if (n == 0) { 42 }
    else if (n == 1) { return self(n - 1); }
    else { self(n - 1) }
}
print(count(2));

for i in 0..3 {
    defer print("turn ", i);
    for j in 0..2 {
        defer print("pair ", i, " ", j);
        if (i == 0) { continue i; };
        if (i == 2) { break i; };
        if (j == 0) { continue; };
        break;
    };
    print("body ", i);
}

// The region and heap are still live when their actions run.
def exit_region() -> long {
    defer print("outside");
    region {
        let a = [4, 9];
        defer print("region ", a[1]);
        heap {
            defer print("heap ", a[0]);
            return a[0] + a[1];
        }
    }
    0
}
print(exit_region());

def inside() -> void {
    defer {
        defer print("nested");
        def inner() -> long { defer print("local"); return 7; };
        for a in 0..2 {
            for b in 0..2 { print(inner(), " ", a, " ", b); break a; }
        }
    }
    for x in 0..1 { if (x == 0) { return; }; }
}
inside();
