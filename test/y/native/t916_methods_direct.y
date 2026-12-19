import method_boxes as boxes;
import method_scale;
let b = boxes.make(3);
print(b.scale().read());
b.reset();
print(b.read());
