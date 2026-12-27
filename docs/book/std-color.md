# std.color — Represent a color

Y's visual modules share one representation, `color.Color`. It is a long written `0xAARRGGBB`. Each pair of hexadecimal digits is one channel: alpha, red, green and blue.

## Make an opaque color

```y,runnable
import std.color;
let ink = color.rgb(32, 64, 128)
println(ink == 0xff204080)
```

```output
true
```

`rgb` supplies alpha 255. A bare `0x204080` has zero in the alpha byte; it is not the same value. Choose channel values between 0 and 255.

## Read a packed pixel

```y,runnable
import std.color;
let pixel: color.Color = 0xff204080
println(color.red(pixel))
println(color.green(pixel))
println(color.blue(pixel))
```

```output
32
64
128
```

Work from the right: `80` in hexadecimal is 128 in decimal. That is the blue channel, not alpha. These functions read components of the numeric value; they do not tell you how a particular file stores its bytes.

## Set opacity

```y,runnable
import std.color;
let glass = color.rgba(32, 64, 128, 96)
println(color.alpha(glass))
```

```output
96
```

Alpha comes last in the argument list even though it occupies the high byte. `with_alpha(ink, 96)` keeps an existing color's red, green and blue. Read them with `red`, `green` and `blue`.

## Change only the alpha channel

```y,runnable
import std.color;
let ink = color.rgb(80, 40, 20)
let tint = color.with_alpha(ink, 128)
println(color.alpha(ink))
println(color.alpha(tint))
println(color.red(tint))
```

```output
255
128
80
```

The original stays opaque. The new alpha is 128 while the red value remains 80. Do not scale red to 40 before calling `blend`: that operation already accounts for opacity.

## Composite one layer over another

```y,runnable
import std.color;
let paper = color.rgb(255, 255, 255)
let clear = color.rgba(255, 0, 0, 0)
println(color.blend(clear, paper) == paper)
```

```output
true
```

The source goes first. A fully transparent source leaves the destination untouched. Change its alpha to 255 and the paper is covered completely. Reversing the arguments reverses the layers.

## Interpolate between endpoints

```y,runnable
import std.color;
let black = color.rgb(0, 0, 0)
let white = color.rgb(200, 200, 200)
println(color.red(color.lerp(black, white, 50)))
```

```output
100
```

The third argument is a percentage. Halfway from 0 to 200 is 100. This is channel interpolation, not source-over compositing. Use it for a color scale or gradient.

## Trace a color into a renderer

[The cube](../../examples/cube/cube.y) extracts individual channels. [The torus renderer](../../examples/donut/torus.y) interpolates between colors with `lerp`. Identify the numeric quantity that selects a position between the two endpoint colors before following the terminal output code.
