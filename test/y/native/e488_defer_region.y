// expect-error: a reference made in this region escapes to 'kept'
let kept = [0];
region {
    let a = kept;
    defer { kept = a; };
    a = [2];
}
print(kept);
