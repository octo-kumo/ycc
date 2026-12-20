type Disk = { id: long };
def view(xs: readonly [Disk]) -> long {
    let d = xs[0];
    d.id
}
let disks = [{ id: 4 }];
print(view(disks));
disks[0].id = 5;
print(view(disks));
