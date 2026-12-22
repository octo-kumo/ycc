// The smallest kernel: bring COM1 up, print, stop.  `print` reaches the
// serial port through y_os_write, which the kernel target replaces.
import kernel;

kernel.init();
print("hello from a Y kernel\n");
println(6 * 7);
kernel.halt();
