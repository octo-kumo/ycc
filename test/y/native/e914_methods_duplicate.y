// expect-error: duplicate method 'read' on Counter
type Counter = { value: long };
type Alias = Counter;
def (c: Counter) read() -> long { c.value };
def (a: Alias) read() -> long { a.value + 1 };
