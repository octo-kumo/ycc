// Regression: BUG-174 (try error-widening unwinds region) and BUG-171 (try/catch inside region)
type PE = { code: long };
type LE = PE | str;
def fail() -> Result<long, PE> { { error: { code: 7 } } }
def stage() -> Result<long, LE> {
    let pre = fail();
    region {
        let _tmp = [1, 2, 3];
        try pre;
    };
    { value: 0 }
}
match stage() {
    { error: e } => println("error:", match e { PE p => p.code as str, str s => s }),
    { value: _ } => println("value"),
}

def caught() -> long {
    let out = 0;
    region {
        out = try fail() catch { PE p => p.code };
    };
    out
}
println(caught());
