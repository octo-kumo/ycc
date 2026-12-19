// expect-error: methods must be declared at module scope
type Counter = { value: long };
def local() -> void {
    def (c: Counter) read() -> long { c.value };
};
