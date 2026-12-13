// expect-error: 'return' cannot leave a deferred action
// expect-error: 'break' cannot leave a deferred action
// expect-error: 'continue' cannot leave a deferred action
// expect-error: 'try' cannot leave a deferred action
// expect-error: 'defer' needs a call or a block
// expect-error: expected a call or block after 'defer', got ';'
// expect-error: 'defer' belongs in a block, not a for clause
def invalid() {
    defer { return; };
    for i in 0..4 {
        defer { for j in 0..2 { break i; } };
        defer { continue; };
    }
    defer { try action(); };
    defer 12;
    defer;
    for (defer print(1); false; ) {}
}
