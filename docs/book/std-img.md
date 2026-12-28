# std.img — Store and encode pixels

An image has a width, a height and mutable pixel storage. You can build and test images without a window. Coordinates start at the upper left. The first coordinate goes right and the second goes down. For illustrations of reflection, resizing and grayscale, see [Draw a Lighthouse](draw-picture.md).

## Address one pixel

```y,runnable
import std.img;
let image = img.create(3, 2)
let red = img.rgb(255, 0, 0)
image.set_pixel(2, 1, red)
println(image.pixel(2, 1) == red)
```

```output
true
```

The bottom-right corner is `(w - 1, h - 1)`. Pixel operations take packed [colors](std-color.md). The backing `px` array contains RGBA bytes, not a list of packed longs. Use methods unless the byte layout is part of your task.

## Composite a pixel

```y,runnable
import std.img;
let sky = img.rgb(40, 80, 120)
let clear = img.rgba(255, 0, 0, 0)
println(img.blend(clear, sky) == sky)
```

```output
true
```

The source color has a red channel of 255 but an alpha of zero. The result is the unchanged background. Change the final zero to 255: an opaque source replaces the background. `blend` returns a color. It does not change the image until you store the result in a pixel.

## Save an independent snapshot

```y,runnable
import std.img;
let image = img.create(2, 2)
let white = img.rgb(255, 255, 255)
image.fill(white)
let before = image.copy()
image.fill(img.rgb(0, 0, 0))
println(before.pixel(0, 0) == white)
```

```output
true
```

An assignment alone would have shared the image. `copy` preserves the previous pixels. `image.restore(before)` copies pixels back into the same image, so any other aliases of the image see the restoration.

## Restore just one region

```y,runnable
import std.img;
let image = img.create(2, 1)
let white = img.rgb(255, 255, 255)
image.fill(white)
let before = image.copy()
image.fill(img.rgb(0, 0, 0))
image.restore(before, 0, 0, 1, 1)
println(image.pixel(0, 0) == white)
println(image.pixel(1, 0) == white)
```

```output
true
false
```

Only the first comparison is true. The four numbers select a region beginning at the top left, one pixel wide and one pixel high. `restore` copies it to the same position in the destination. For a different destination offset, use `blit` from [std.draw](std-draw.md).

## Change dimensions

```y,runnable
import std.img;
let image = img.create(8, 6)
let cut = image.crop(2, 1, 3, 4)
println(cut.w, " by ", cut.h)
```

```output
3 by 4
```

The final pair is width and height, not the opposite corner. A crop selects a rectangle. A resize instead resamples the image into new dimensions. Use `resize(w, h, smooth: false)` for a sharp pixel grid, `flip_h` and `flip_v` to mirror, and `to_gray` to remove color.

## Reflect across an axis

```y,runnable
import std.img;
let image = img.create(3, 1)
let green = img.rgb(0, 180, 0)
image.set_pixel(0, 0, green)
let mirror = image.flip_h()
println(mirror.pixel(2, 0) == green)
println(image.pixel(0, 0) == green)
```

```output
true
true
```

Both tests pass: the marked leftmost pixel is at the right of the new image, and the source has not moved. A vertical flip works on rows. Like a flip, `resize` and `to_gray` return an image; remember to keep the result.

## Encode and decode in memory

```y,runnable
import std.img;
let original = img.create(2, 1)
original.fill(img.rgb(10, 20, 30))
let bytes = original.encode_png()
match img.decode(bytes) {
    { value: copy } => println(copy.px == original.px),
    { error: e } => println(e.message)
}
```

```output
true
```

`encode_png` returns bytes, not a file. The round trip checks the pixels, not whether two encoders happened to choose identical compression. Other encoders include BMP and PPM. `format` inspects input bytes; only a successful decode gives a usable image.

## Recognize input before decoding

```y,runnable
import std.img;
let data = b"BM"
println(img.format(data))
if let { error: e } = img.decode(data) { println(e.message) }
```

```output
bmp
invalid bmp image
```

The two bytes suffice to identify a possible BMP but not to describe its dimensions or pixels. The detector recognizes PNG, BMP, GIF, JPEG and PNM. An empty format means unknown input. Do not infer writable formats from the input list. The three encoders are `encode_png`, `encode_bmp` and `encode_ppm`. The file saver chooses between them by extension.

## Choose an encoder without touching the disk

```y,runnable
import std.img;
let im = img.create(2, 1)
im.fill(img.rgb(60, 90, 120))
println(img.format(im.encode_bmp()))
println(img.format(im.encode_ppm()))
```

```output
bmp
pnm
```

The detector gives a **family** name for the second result. PPM is the color pixmap member of the PNM family. Both calls made new byte arrays; neither chose a filename. If the receiver expects a PNG, changing the filename of the BMP bytes does not convert them.

## Save to disk

Run in a scratch directory. This writes `swatch.png`.

```y,native
import std.img;
let image = img.create(48, 32)
image.fill(img.rgb(32, 64, 128))
if let { error: e } = image.save("swatch.png") {
    eprintln(e.message)
} else {
    println("saved")
}
```

```output
saved
```

`save` returns `Result<void, img.Error>`. `img.load(path)` may instead return an image or an error. Inspect the optional nested I/O error to distinguish file access from format problems. For drawing shapes import [std.draw](std-draw.md) directly.

## Reopen the saved image

Keep `swatch.png` from the previous step. Run this second program from the same directory. It has no access to the original in-memory image.

```y,native
import std.img;
match img.load("swatch.png") {
    { value: image } => {
        println(image.w, " by ", image.h)
        println(image.pixel(0, 0) == img.rgb(32, 64, 128))
    },
    { error: e } => eprintln(e.message)
}
```

```output
48 by 32
true
```

The dimensions check the image shape. The comparison checks one decoded pixel. Make a different swatch in the first program, then run this one again without changing it. The size should stay the same and the second answer should become false. A [color key](workshop-pixels.md) gives us a reason to test several different pixels.

## Separate an image from its file

In [the poster](../../examples/play/poster.y), compare the dimensions of the in-memory image with the byte count obtained from `encode_png`. Change just the drawing, not the dimensions. The storage needed for raw pixels stays fixed; the size of the encoded file can change.
