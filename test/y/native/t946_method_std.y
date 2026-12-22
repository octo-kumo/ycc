import std.img
import { fill as paint } from std.img
import std.draw
import std.gui
import std.audio

def apply(im: img.Image, f: (img.Image, long) -> long) { f(im, 7) }
let im = img.new_image(2, 2)
apply(im, img.fill)
println(im.pixel(0, 0))
paint(color: 8, im: im)
println(img.pixel(im, 1, 1))
img.fill(im, c: 9)
img.set_pixel(im, 1, 1, c: 10)
let copy = img.copy
let snapshot = copy(im)
draw.fill_rect(im, 0, 0, 2, 2, 0xffffffff)
println(snapshot.pixel(0, 0), " ", snapshot.pixel(1, 1), " ", im.pixel(1, 1))
println(img.resize(im, 1, 1).flip_h().encode_png() == img.encode_png(im.resize(1, 1)))

let w = gui.open_headless(2, 2)
w.clear(255)
gui.present(w)
println(w.pixel(1, 1) == gui.pixel(w, 1, 1))
w.close()
let sound = audio.new_sound(44100, 2, 12)
println(sound.frames(), " ", audio.frames(sound.to_mono()))
println(upper("ok"), " ", ["A", "B"].map(lower))
let rep = replace
println(rep("aa", "a", "b"), pad_left("x", 4))
println([" A ", "B "].map(trim).map(lower))
let split_on = split
let get_byte = byte_at
println(split_on("a,b", ","), " ", get_byte("abc", 1))
