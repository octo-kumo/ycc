// expect-error: region
type PE = { code: long };
type LE = PE | str;
def stage() -> Result<long, LE> {
    region {
        let local: Result<long, PE> = { error: { code: 7 } };
        try local;
    };
    { value: 0 }
}
println(stage());
