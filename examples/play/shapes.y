// Unions, methods and match. The AST and Types stages show how each case
// is resolved before any code is made.

type Circle = { r: float };
type Rect = { w: float, h: float };
type Shape = Circle | Rect;

def (s: Shape) area() -> float {
    match s {
        Circle c => 3.14159 * c.r * c.r,
        Rect { w, h } => w * h
    }
}

def (r: Rect) is_square() -> bool { r.w == r.h }

let desk: Rect = { w: 1.6, h: 0.8 };
let plate: Circle = { r: 0.13 };
let shapes: [Shape] = [];
shapes += desk;
shapes += plate;

let total = 0.0;
for s in shapes {
    let a = s.area();
    total += a;
    println(f"{a:.3f} m2")
}
println(f"total {total:.3f} m2, square desk: {desk.is_square()}")
