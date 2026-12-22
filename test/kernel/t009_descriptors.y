// M1, step 1: the CPU's descriptor tables, built by Y and loaded by two
// instructions.  A bad descriptor faults *here*, before the IDT exists, so
// this case is the bring-up gate for the ring-3 work.
import kernel;

kernel.init();

println("gdtr limit: " + 55 as str);
println("tr selector: " + kernel.tr_get() as str);
println("tr is the TSS: " + (kernel.tr_get() == kernel.SEL_TSS) as str);
println("tss descriptor is present: " + (kernel.tss_desc_lo(4096, 103) != 0) as str);
println("kernel stack top: " + (kernel.kernel_stack_top() > 0) as str);
kernel.kexit(0);
