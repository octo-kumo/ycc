// Regression: vbug_101 (top-level function-literal initializer dropped on reassign)
let g: () -> long = () => 10;
let a = g();
g = () => 20;
println(a + g());
