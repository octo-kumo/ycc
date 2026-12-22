type Image = { color: long }
def dostuff(im: Image, paint: (Image, long) -> long) { paint(im, 42) }
let img: Image = { color: 0 }
println(fill(img, 7))
def (im: Image) fill(color: long = 11) -> long { im.color = color }
println(img.fill())
println(fill(im: img))
println(dostuff(img, fill))
let paint = fill
println(paint(img, 5), " ", img.color)
def shadow(fill: long) { fill + img.fill(2) }
println(shadow(3))

type Box = { size: long }
def (im: Image) read() -> long { im.color }
def (b: Box) read() -> long { b.size }
let box: Box = { size: 8 }
let get: (Box) -> long = read
println(read(img), " ", read(box), " ", get(box), " ", box.read())

type Other = { size: long }
def (b: Other) read() -> long { -b.size }
let other: Other = box
let read_other: (Other) -> long = read
println(read(other), " ", read_other(other), " ", [other].map(read))
