# std.math — Distances and Directions

Imagine a point that moves on a grid. Start at the origin. Positive `x` goes right and positive `y` goes **up**. We will ask how far it moved, which way it went and how to reconstruct a step from a direction. None of the examples needs a graphics library.

## Find the length of a diagonal

```y,runnable
import std.math;
let dx = 3.0
let dy = 4.0
println(math.sqrt(dx * dx + dy * dy))
```

```output
5.000000
```

A horizontal step of three and a vertical step of four form the short sides of a right triangle. The sum of their squares is 25. The direct distance is the square root of 25, **not** the seven units you would walk along the two sides.

## Avoid an oversized intermediate

```y,runnable
import std.math;
let dx = 3.0e200
let dy = 4.0e200
println(math.is_inf(dx * dx))
println(math.hypot(dx, dy) / 1.0e200)
```

```output
true
5.000000
```

Even the first square is too large for a `float`, but the **distance** fits. `hypot` can rescale its work. We divided the result by the size of one step to display the familiar answer. For two coordinates prefer `hypot` to forming the squares yourself.

## Decide whether the point lies inside a circle

```y,runnable
import std.math;
let radius = 5.0
let distance = math.hypot(-3.0, 4.0)
println(distance < radius)
println(distance <= radius)
```

```output
false
true
```

A negative horizontal step changes the direction, not the distance. The point sits exactly on the circle. Choosing `<` or `<=` is a choice about whether the edge counts. For measurements with uncertainty, define that policy in the units of the application.

## Convert degrees to radians

```y,runnable
import std.math;
let degrees = 90.0
let radians = degrees * math.pi / 180.0
println(radians)
```

```output
1.570796
```

A half turn is 180 degrees or `pi` radians. A quarter turn is half of that. Keep the original value of `radians` for further work. The six places printed above are only a display.

## Project a step onto the axes

```y,runnable
import std.math;
let step = 10.0
let angle = math.pi / 6.0
println(step * math.cos(angle))
println(step * math.sin(angle))
```

```output
8.660254
5.000000
```

Measure the angle counterclockwise from the positive horizontal axis. The horizontal part uses cosine. The vertical part uses sine. Try zero radians: the point should move entirely to the right. On an image whose row index increases **downwards**, subtract the vertical part from the current row to move up.

## Find a slope

```y,runnable
import std.math;
let angle = math.pi / 4.0
println(math.tan(angle))
```

```output
1.000000
```

A slope of one means one unit up for each unit right. Mathematically, tangent divides sine by cosine. Near the vertical direction a tiny horizontal part makes this ratio very large. Do not use a test for infinite tangent to recognize vertical lines.

## Recover an angle from a slope

```y,runnable
import std.math;
let slope = 1.0
let angle = math.atan(slope)
println(angle * 180.0 / math.pi)
```

```output
45.000000
```

A slope alone cannot distinguish a step right and up from one left and down. Both ratios are positive. If the original coordinates are available, keep both.

## Choose the correct quadrant

```y,runnable
import std.math;
let x = -1.0
let y = 1.0
let angle = math.atan2(y, x)
println(angle * 180.0 / math.pi)
```

```output
135.000000
```

`atan2` takes **y first**. The point is left of the origin and above it, so the angle is between 90 and 180 degrees. Swapping the arguments describes a different point. If both components are zero, decide what “no motion” means before trying to draw an arrow.

## Start with a fraction of the length

```y,runnable
import std.math;
let fraction = 0.5
println(math.asin(fraction) * 180.0 / math.pi)
println(math.acos(fraction) * 180.0 / math.pi)
```

```output
30.000000
60.000000
```

The first line asks which angle has a **vertical** component equal to half the length. The second asks about a **horizontal** component. Both expect a fraction between -1 and 1, not an unscaled distance. They choose conventional angles; neither single fraction tells the whole story about direction.

## Compare a computed position

```y,runnable
import std.math;
let y = 10.0 * math.sin(math.pi / 6.0)
let difference = math.fabs(y - 5.0)
println(difference < 0.000001)
```

```output
true
```

This exercise asks for agreement to within one millionth of a grid unit. The visible six-place display in the earlier example was not a proof of exact equality. Pick a tolerance meaningful for your own grid.

**Try it.** Move from `(2, 3)` to `(5, 7)`. Subtract the starting coordinates before finding the distance and angle. Then move back. The length should stay the same. Which components and which quadrant change?
