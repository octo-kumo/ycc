# Arrays & Slices

Arrays in Y are homogeneous and growable. Operators make the difference between copying and in-place mutation explicit.

## Copying vs. mutating

`+=` pushes an element or appends another array in place, `*=` prepends in place, and `+` allocates a new array while leaving the original unchanged:

```y,runnable
let xs = [1, 2, 3];
xs += 4;            // push: [1, 2, 3, 4]
xs *= 0;            // prepend: [0, 1, 2, 3, 4]
xs += [9, 10];      // append elements
let ys = xs + [11]; // new array; xs untouched

println("xs =", xs);
println("ys =", ys);
```

## Single-evaluation targets

The left-hand side of a compound assignment is evaluated once. In `grid[f()] += 1`, `f()` runs a single time:

```y,runnable
let grid = [[1, 2], [3, 4]];
let f = def() -> long {
    println("called");
    0
};
grid[f()] += 1;
println("grid =", grid);
```

## Fixed arrays and slices

Use `[value; count]` for a fixed-length array and `xs[lo:hi]` to slice an array or string. Omitting `lo` starts at `0`; omitting `hi` runs to `len(xs)`:

```y,runnable
let zeros: [long; 4] = [0; 4];
let nums = [10, 20, 30, 40, 50];
println("zeros:", zeros);
println("middle:", nums[1:4]);
println("tail:", nums[3:]);
```
