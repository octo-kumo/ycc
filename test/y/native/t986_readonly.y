type Disk = { id: long };
def view(xs: readonly [Disk]) -> long {
    let d = xs[0];
    d.id
}
let disks = [{ id: 4 }];
println(view(disks));
disks[0].id = 5;
println(view(disks));
