// A trap in a kernel: the prelude's y_div_zero is replaced by one that
// writes the message to COM1 and stops, instead of calling write(2).
import kernel;

kernel.init();
print("before\n");
let z = 0;
println(1 / z);
print("after\n");
