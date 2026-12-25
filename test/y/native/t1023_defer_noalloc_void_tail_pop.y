let ran = 0;
def pd(xs: [long]) noalloc -> void {
    defer { ran = ran + 1; };
    xs.pop();
}
def ps(xs: [long]) noalloc -> void {
    defer { ran = ran + 10; };
    xs.shift();
}
let a = [1, 2, 3, 4];
pd(a);
ps(a);
println(len(a), " ", ran);
