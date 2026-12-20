// expect-error: cannot mix Fd and long without an explicit conversion
// expect-error: invalid fields for Item.Disk
distinct type Fd = long;
enum Item { Disk { id: long }, Mount { id: long } };
print(Fd(1) + 1);
let disk = Item.Disk { name: "wrong" };
