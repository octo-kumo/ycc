import method_boxes as boxes;
import method_scale;
let b = boxes.make(3);
println(b.scale().read());
b.reset();
println(b.read());
