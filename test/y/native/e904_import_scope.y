// expect-error: undefined function 'hidden'
// expect-error: undefined function 'point'
// expect-error: unknown type 'Point'
import { LIMIT } from "./m900.y";
hidden(1);
point(2);
let p: Point = { x: 1, y: 2 };
