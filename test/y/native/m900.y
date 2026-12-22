println("init");
type Point = { x: long, y: long };
const LIMIT = 12;
let count = 1;
def hidden(n: long) -> long { n + count };
def point(x: long, y: long = 4) -> Point { { x: hidden(x), y: y } };
export { Point, LIMIT,
    count, point };
