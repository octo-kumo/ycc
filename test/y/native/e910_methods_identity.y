// expect-error: record has no field 'area'
// expect-error: record has no field 'perimeter'
type A = { w: long };
type B = { w: long };
def (x: A) area() -> long { x.w * x.w };
def (x: A) perimeter() -> long { 4 * x.w };
let a: A = { w: 5 };
let b: B = a;
let plain = { w: 5 };
b.area();
plain.perimeter();
