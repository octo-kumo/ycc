distinct type Fd = long;
distinct type MountId = long;
enum Item { Disk { id: long }, Mount { id: long } };
let file: Fd = Fd(7);
let id: MountId = 4 as MountId;
println(file as long, " ", id as long);
def show(item: Item) {
    match item {
        Item.Disk d => println("disk ", d.id),
        Item.Mount m => println("mount ", m.id)
    };
}
let item = Item.Mount { id: 4 };
show(item);
show(Item.Disk { id: 3 });
match item {
    Item.Disk => println("unexpected"),
    Item.Mount m => println(m.id)
};
