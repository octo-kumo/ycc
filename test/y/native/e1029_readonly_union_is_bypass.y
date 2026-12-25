// expect-error: cannot modify through readonly view
type R = { v: long };
let r: R = { v: 1 };
let u: readonly R | str = r;
if (u is R) {
    u.v = 2;
};
