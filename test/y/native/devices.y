export { Fd, Item, inspect };
distinct type Fd = long;
enum Item { Disk { id: Fd }, Mount { id: Fd } };
def inspect(item: readonly Item) -> long {
    match item {
        Item.Disk d => d.id as long,
        Item.Mount m => m.id as long
    }
}
