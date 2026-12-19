// expect-error: record has no field 'scale'
import method_forward;
let b = method_forward.make();
print(b.read());
b.scale();
