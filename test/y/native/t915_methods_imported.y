import { Box as Parcel, make as new_box } from method_boxes;
import { scale } from method_scale;

let p: Parcel = new_box(4);
let alias = p;
println(p.scale().read());
println(alias.read());
println(new_box(5).scale(factor: 3).read());
let boxes: [Parcel] = [p];
println(boxes[0].read());
