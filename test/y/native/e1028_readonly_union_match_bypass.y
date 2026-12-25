// expect-error: cannot modify through readonly view
type R = { v: long };
let r: R = { v: 1 };
let u: readonly R | str = r;
match u {
    R x => { x.v = 2; },
    str _ => {},
};
