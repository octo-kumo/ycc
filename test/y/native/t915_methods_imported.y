import { Box as Parcel, make as new_box } from method_boxes;
import { scale } from method_scale;

let p: Parcel = new_box(4);
let alias = p;
print(p.scale().read());
print(alias.read());
print(new_box(5).scale(factor: 3).read());
let boxes: [Parcel] = [p];
print(boxes[0].read());
