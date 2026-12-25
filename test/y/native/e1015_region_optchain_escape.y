// expect-error: escapes
type Box = { xs: [long] };
let out: long? = none;
region {
    let b: Box? = some({ xs: [42] });
    out = b?.xs?.pop();
};
println(out);
