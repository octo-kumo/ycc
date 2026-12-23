// type(T): names as written, kinds, fields, cases and nested types.
import reflect;
type Point = { x: long, y?: float };
type Shape = Point | long;
distinct type Id = long;
type Box<T> = { v: T, more: [T] };
type Tree = { kids: [Tree], at: Point };
enum Node(line: long = 1) { Id { v: str }, Break, Bin { l: Node, r: Node } };
type Hdr = packed { size: u32be, tag: u8 };
def line(t: reflect.Type) -> str { t.name + ":" + t.kind + (t.of.length > 0 ? "(" + join(t.of.map(o => line_of(o)), ",") + ")" : "") }
def line_of(t: reflect.Type) -> str { line(t) }
def show(t: reflect.Type) {
    println(line(t));
    for f in t.fields { println("  ", f.name, f.optional ? "?" : "", " ", line(f.type)) }
    for c in t.cases { println("  case ", c.name, " ", join(c.fields.map(f => f.name + (f.optional ? "?" : "") + ":" + f.type.name), " ")) }
}
show(type(Point)); show(type(Shape)); show(type(Id)); show(type(Box<Box<long>>)); show(type(Tree));
show(type(Node)); show(type(Hdr)); show(type({ str => [Point?] })); show(type((long, u8) -> str)); show(type((long, str)));
show(type(Node.Id)); show(type({ a: long, b: { c: bool } })); show(type([byte; 4])); show(type(reflect.Type)); show(type(long));
def name_of<T>(x: T) -> str { type(T).name }
println(name_of([1]), " ", name_of(some("x")), " ", name_of((1, 2.0)));
let b: Box<str> = { v: "", more: [] };
println(name_of(b), type(Box<str>).fields.length);
let type = 3; println(type < 4);
