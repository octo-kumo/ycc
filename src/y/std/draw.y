// std/draw.y -- integer raster drawing on straight RGBA img.Image values.
// No display or window dependency. Pixel centres and end points are integral.
import img;
import math;
import color as clr;

export { blend_pixel, fill_rect, rect, line, polyline, fill_ellipse, fill_circle, ellipse, circle, triangle, fill_triangle, fill_trapezoid, gradient_v, gradient_h, flood_fill, blit, Point, Bounds, in_ellipse };

type Point = { x: long, y: long };
type Bounds = { x: long, y: long, w: long, h: long };

/** Composite `c` (`0xAARRGGBB`) over one pixel. Unlike set_pixel, zero alpha is a no-op. */
def (im: img.Image) blend_pixel(x: long, y: long, c: clr.Color) -> void {
    over(im, x, y, c);
};

def over(im: img.Image, x: long, y: long, c: clr.Color) -> void {
    let a = clr.alpha(c);
    if (a == 255) { im.set_pixel(x, y, c); }
    else if (a != 0) { im.set_pixel(x, y, clr.blend(c, im.pixel(x, y))); };
};

// Inclusive span, already clipped. Also used by flood_fill once the resulting
// colour has been computed for the whole connected region.
def replace_span(im: img.Image, x0: long, x1: long, y: long, c: clr.Color) -> void {
    let r = clr.red(c) as byte;
    let g = clr.green(c) as byte;
    let b = clr.blue(c) as byte;
    let a = clr.alpha(c) as byte;
    let i = (y * im.w + x0) * 4;
    let end = i + (x1 - x0 + 1) * 4;
    while (i < end) {
        im.px[i] = r;
        im.px[i + 1] = g;
        im.px[i + 2] = b;
        im.px[i + 3] = a;
        i += 4;
    };
};

// A translucent stroke must composite at most once at each pixel, even where
// its round stamps, joins or segments intersect. Opaque strokes need no mask.
type Coverage = { left: long, top: long, stride: long, bits: [long] };

def coverage(im: img.Image, x0: long, y0: long, x1: long, y1: long, r: long, color: long) -> Coverage? {
    if (clr.alpha(color) == 255) { return none; };
    let left = math.max(0, x0 - r);
    let top = math.max(0, y0 - r);
    let w = math.min(im.w, x1 + r + 1) - left;
    let h = math.min(im.h, y1 + r + 1) - top;
    if (w <= 0 || h <= 0) { return none; };
    let bits: [long] = [];
    let n = (w * h + 63) / 64;
    while (bits.length < n) { bits += 0; };
    let mask: Coverage = { left: left, top: top, stride: w, bits: bits };
    some(mask)
};

def span(im: img.Image, x0: long, x1: long, y: long, color: long, mask: Coverage?) -> void {
    if (y < 0 || y >= im.h || clr.alpha(color) == 0) { return; };
    let x = math.max(0, x0);
    let end = math.min(im.w - 1, x1);
    if (x > end) { return; };
    if (clr.alpha(color) == 255) {
        replace_span(im, x, end, y, color);
        return;
    };
    while (x <= end) {
        if (mask != none) {
            let m = mask!;
            let i = (y - m.top) * m.stride + x - m.left;
            let bit = 1 << (i & 63);
            let word = i >> 6;
            if ((m.bits[word] & bit) != 0) { x += 1; continue; };
            m.bits[word] = m.bits[word] | bit;
        };
        over(im, x, y, color);
        x += 1;
    };
};

/** Fill the w by h rectangle with top left (x,y). */
def (im: img.Image) fill_rect(x: long, y: long, w: long, h: long, color: long) -> void {
    if (w <= 0 || h <= 0 || x >= im.w || x <= -w || clr.alpha(color) == 0) { return; };
    let row = math.max(0, y);
    let bottom = math.min(im.h, y + h);
    while (row < bottom) {
        span(im, x, x + w - 1, row, color, none);
        row += 1;
    };
};

/** Stroke a rectangle inward, covering each corner just once. */
def (im: img.Image) rect(x: long, y: long, w: long, h: long, color: long, width: long = 1) -> void {
    if (w <= 0 || h <= 0 || width <= 0 || x >= im.w || x <= -w || clr.alpha(color) == 0) { return; };
    let row = math.max(0, y);
    let bottom = math.min(im.h, y + h);
    while (row < bottom) {
        if (width * 2 >= w || row < y + width || row >= y + h - width) {
            span(im, x, x + w - 1, row, color, none);
        } else {
            span(im, x, x + width - 1, row, color, none);
            span(im, x + w - width, x + w - 1, row, color, none);
        };
        row += 1;
    };
};

// Round brush centred at an integer pixel. Radius zero is a single pixel.
def stamp(im: img.Image, cx: long, cy: long, r: long, color: long, mask: Coverage?) -> void {
    if (r == 0 && mask == none) { over(im, cx, cy, color); return; };
    let y = math.max(0, cy - r);
    let end = math.min(im.h - 1, cy + r);
    while (y <= end) {
        let dy = y - cy;
        let dx = math.isqrt(r * r - dy * dy);
        span(im, cx - dx, cx + dx, y, color, mask);
        y += 1;
    };
};

// Bresenham in closed form: skip invisible steps on the major axis without
// resetting the error at a rounded, clipped endpoint. Ties step forward.
def segment(im: img.Image, x0: long, y0: long, x1: long, y1: long, r: long, color: long, mask: Coverage?) -> void {
    if (math.max(x0, x1) < -r || math.min(x0, x1) >= im.w + r
        || math.max(y0, y1) < -r || math.min(y0, y1) >= im.h + r) { return; };
    let dx = math.abs(x1 - x0);
    let dy = math.abs(y1 - y0);
    let sx = if (x0 < x1) { 1 } else { -1 };
    let sy = if (y0 < y1) { 1 } else { -1 };
    if (dx == 0 && dy == 0) { stamp(im, x0, y0, r, color, mask); return; };
    if (dx >= dy) {
        let i = math.max(0, if (sx > 0) { -r - x0 } else { x0 - im.w + 1 - r });
        let end = math.min(dx, if (sx > 0) { im.w - 1 + r - x0 } else { x0 + r });
        while (i <= end) {
            stamp(im, x0 + sx * i, y0 + sy * ((i * dy + dx / 2) / dx), r, color, mask);
            i += 1;
        };
    } else {
        let i = math.max(0, if (sy > 0) { -r - y0 } else { y0 - im.h + 1 - r });
        let end = math.min(dy, if (sy > 0) { im.h - 1 + r - y0 } else { y0 + r });
        while (i <= end) {
            stamp(im, x0 + sx * ((i * dx + dy / 2) / dy), y0 + sy * i, r, color, mask);
            i += 1;
        };
    };
};

/** Inclusive line with a round brush of radius (width-1)/2. */
def (im: img.Image) line(x0: long, y0: long, x1: long, y1: long, color: long, width: long = 1) -> void {
    if (width <= 0 || clr.alpha(color) == 0) { return; };
    let r = (width - 1) / 2;
    let mask: Coverage? = none;
    if (r > 0) {
        mask = coverage(im, math.min(x0, x1), math.min(y0, y1), math.max(x0, x1), math.max(y0, y1), r, color);
    };
    segment(im, x0, y0, x1, y1, r, color, mask);
};

/** Join successive points, optionally closing back to the first point. */
def (im: img.Image) polyline(points: [Point], color: long, width: long = 1, closed: bool = false) -> void {
    if (points.length == 0 || width <= 0 || clr.alpha(color) == 0) { return; };
    let r = (width - 1) / 2;
    let first = points[0];
    if (points.length == 1) { stamp(im, first.x, first.y, r, color, none); return; };
    let mask: Coverage? = none;
    if (clr.alpha(color) != 255) {
        let x0 = first.x;
        let y0 = first.y;
        let x1 = x0;
        let y1 = y0;
        let i = 1;
        while (i < points.length) {
            let p = points[i];
            x0 = math.min(x0, p.x);
            y0 = math.min(y0, p.y);
            x1 = math.max(x1, p.x);
            y1 = math.max(y1, p.y);
            i += 1;
        };
        mask = coverage(im, x0, y0, x1, y1, r, color);
    };
    let prev = first;
    let i = 1;
    while (i < points.length) {
        let p = points[i];
        segment(im, prev.x, prev.y, p.x, p.y, r, color, mask);
        prev = p;
        i += 1;
    };
    if (closed) { segment(im, prev.x, prev.y, first.x, first.y, r, color, mask); };
};

// Half-width of an ellipse at a given offset. Use exact integer arithmetic
// for ordinary radii, but avoid overflowing the fourth-degree product.
def extent(rx: long, ry: long, dy: long) -> long {
    if (dy == 0) { return rx; };
    let t = ry * ry - dy * dy;
    if (rx == ry) { return math.isqrt(t); };
    if (rx * ry <= 3037000499) { return math.isqrt(rx * rx * t / (ry * ry)); };
    (math.sqrt(t as float) * (rx as float) / (ry as float)) as long
};

/** Whether a pixel centre belongs to the filled ellipse, including the edge. */
def in_ellipse(cx: long, cy: long, rx: long, ry: long, x: long, y: long) -> bool {
    if (rx < 0 || ry < 0 || math.abs(y - cy) > ry) { return false; };
    math.abs(x - cx) <= extent(rx, ry, y - cy)
};

def solid_ellipse(im: img.Image, cx: long, cy: long, rx: long, ry: long, color: long) -> void {
    if (rx < 0 || ry < 0 || clr.alpha(color) == 0 || cx + rx < 0 || cx - rx >= im.w) { return; };
    let y = math.max(0, cy - ry);
    let end = math.min(im.h - 1, cy + ry);
    while (y <= end) {
        let dx = extent(rx, ry, y - cy);
        span(im, cx - dx, cx + dx, y, color, none);
        y += 1;
    };
};

/** Fill an ellipse, including the axes' endpoints. */
def (im: img.Image) fill_ellipse(cx: long, cy: long, rx: long, ry: long, color: long) -> void {
    solid_ellipse(im, cx, cy, rx, ry, color);
};

/** Fill a disc of radius r. */
def (im: img.Image) fill_circle(cx: long, cy: long, r: long, color: long) -> void {
    solid_ellipse(im, cx, cy, r, r, color);
};

def oval(im: img.Image, cx: long, cy: long, rx: long, ry: long, color: long, width: long) -> void {
    if (rx < 0 || ry < 0 || width <= 0 || clr.alpha(color) == 0) { return; };
    let r = width / 2;
    if (cx + rx < -r || cx - rx >= im.w + r || cy + ry < -r || cy - ry >= im.h + r) { return; };
    if (rx == 0 && ry == 0) { stamp(im, cx, cy, r, color, none); return; };
    if (rx == 0 || ry == 0) {
        let dx = if (rx == 0) { r } else { rx };
        let dy = if (ry == 0) { r } else { ry };
        let y = math.max(0, cy - dy);
        let end = math.min(im.h - 1, cy + dy);
        while (y <= end) { span(im, cx - dx, cx + dx, y, color, none); y += 1; };
        return;
    };
    let mask = coverage(im, cx - rx, cy - ry, cx + rx, cy + ry, r, color);
    // Sample both axes so shallow and steep arcs are equally connected.
    let y = math.max(-r, cy - ry);
    let bottom = math.min(im.h - 1 + r, cy + ry);
    while (y <= bottom) {
        let dx = extent(rx, ry, y - cy);
        stamp(im, cx - dx, y, r, color, mask);
        if (dx > 0) { stamp(im, cx + dx, y, r, color, mask); };
        y += 1;
    };
    let x = math.max(-r, cx - rx);
    let right = math.min(im.w - 1 + r, cx + rx);
    while (x <= right) {
        let dy = extent(ry, rx, x - cx);
        stamp(im, x, cy - dy, r, color, mask);
        if (dy > 0) { stamp(im, x, cy + dy, r, color, mask); };
        x += 1;
    };
};

/** Stroke an ellipse with a centred brush of radius width/2. */
def (im: img.Image) ellipse(cx: long, cy: long, rx: long, ry: long, color: long, width: long = 1) -> void {
    oval(im, cx, cy, rx, ry, color, width);
};

/** Stroke a circle with a centred brush of radius width/2. */
def (im: img.Image) circle(cx: long, cy: long, r: long, color: long, width: long = 1) -> void {
    oval(im, cx, cy, r, r, color, width);
};

/** Join all three corners, with the same round brush as line. */
def (im: img.Image) triangle(ax: long, ay: long, bx: long, by: long, cx: long, cy: long, color: long, width: long = 1) -> void {
    if (width <= 0 || clr.alpha(color) == 0) { return; };
    let r = (width - 1) / 2;
    let mask = coverage(im, math.min(ax, math.min(bx, cx)), math.min(ay, math.min(by, cy)),
        math.max(ax, math.max(bx, cx)), math.max(ay, math.max(by, cy)), r, color);
    segment(im, ax, ay, bx, by, r, color, mask);
    segment(im, bx, by, cx, cy, r, color, mask);
    segment(im, cx, cy, ax, ay, r, color, mask);
};

// For positive d, floor(n/d) rather than truncation toward zero.
def floor_div(n: long, d: long) -> long {
    if (n < 0) { (n - d + 1) / d } else { n / d }
};

/** Fill all integer points on or inside a nondegenerate triangle. */
def (im: img.Image) fill_triangle(ax: long, ay: long, bx: long, by: long, cx: long, cy: long, color: long) -> void {
    let area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    if (area == 0 || clr.alpha(color) == 0) { return; };
    let sign = if (area > 0) { 1 } else { -1 };
    let y = math.max(0, math.min(ay, math.min(by, cy)));
    let end = math.min(im.h - 1, math.max(ay, math.max(by, cy)));
    let x0 = math.max(0, math.min(ax, math.min(bx, cx)));
    let x1 = math.min(im.w - 1, math.max(ax, math.max(bx, cx)));
    if (x0 > x1) { return; };
    // Each directed edge gives a half-plane. At row y it either bounds
    // one end of the span, or is horizontal and already handled above.
    let ab = (by - ay) * sign;
    let bc = (cy - by) * sign;
    let ca = (ay - cy) * sign;
    while (y <= end) {
        let lo = x0;
        let hi = x1;
        let a = (bx - ax) * (y - ay) * sign;
        let b = (cx - bx) * (y - by) * sign;
        let c = (ax - cx) * (y - cy) * sign;
        if (ab > 0) { hi = math.min(hi, ax + floor_div(a, ab)); }
        else if (ab < 0) { lo = math.max(lo, ax - floor_div(a, -ab)); };
        if (bc > 0) { hi = math.min(hi, bx + floor_div(b, bc)); }
        else if (bc < 0) { lo = math.max(lo, bx - floor_div(b, -bc)); };
        if (ca > 0) { hi = math.min(hi, cx + floor_div(c, ca)); }
        else if (ca < 0) { lo = math.max(lo, cx - floor_div(c, -ca)); };
        span(im, lo, hi, y, color, none);
        y += 1;
    };
};

/** Interpolate left edge and width between two inclusive horizontal rows. */
def (im: img.Image) fill_trapezoid(x_top: long, w_top: long, x_bot: long, w_bot: long, y0: long, y1: long, color: long) -> void {
    let rows = y1 - y0;
    if (rows <= 0 || w_top < 0 || w_bot < 0 || clr.alpha(color) == 0) { return; };
    let y = math.max(0, y0);
    let end = math.min(im.h - 1, y1);
    while (y <= end) {
        let x = x_top + (x_bot - x_top) * (y - y0) / rows;
        let w = w_top + (w_bot - w_top) * (y - y0) / rows;
        span(im, x, x + w - 1, y, color, none);
        y += 1;
    };
};

// Interpolate straight channels using an 8-bit fraction. The clipped part
// of a gradient has the same colour it would have in the unclipped image.
def gradient_color(a: long, b: long, offset: long, size: long) -> long {
    if (size <= 1) { return a; };
    let t = offset * 255 / (size - 1);
    let color = 0;
    let shift = 0;
    while (shift <= 24) {
        let first = (a >> shift) & 255;
        let last = (b >> shift) & 255;
        color = color | ((first + (last - first) * t / 255) << shift);
        shift += 8;
    };
    color
};

/** Vertical gradient including both endpoint colours. */
def (im: img.Image) gradient_v(x: long, y: long, w: long, h: long, top: long, bottom: long) -> void {
    if (w <= 0 || h <= 0 || x >= im.w || x <= -w) { return; };
    let row = math.max(0, y);
    let end = math.min(im.h, y + h);
    while (row < end) {
        span(im, x, x + w - 1, row, gradient_color(top, bottom, row - y, h), none);
        row += 1;
    };
};

/** Horizontal gradient including both endpoint colours. */
def (im: img.Image) gradient_h(x: long, y: long, w: long, h: long, left: long, right: long) -> void {
    if (w <= 0 || h <= 0 || y >= im.h || y <= -h) { return; };
    let col = math.max(0, x);
    let end = math.min(im.w, x + w);
    let top = math.max(0, y);
    let bottom = math.min(im.h, y + h);
    while (col < end) {
        let color = gradient_color(left, right, col - x, w);
        let row = top;
        while (row < bottom) {
            over(im, col, row, color);
            row += 1;
        };
        col += 1;
    };
};

def seed_row(im: img.Image, stack: [long], left: long, right: long, y: long, old: long) -> void {
    let x = left;
    let run = false;
    while (x <= right) {
        let match_pixel = im.pixel(x, y) == old;
        if (match_pixel && !run) { stack.push(y * im.w + x); };
        run = match_pixel;
        x += 1;
    };
};

/** Composite over a four-connected region of exactly matching RGBA pixels.
Returns the number changed and optionally writes their bounding rectangle. */
def (im: img.Image) flood_fill(x: long, y: long, color: long, bounds?: Bounds) -> long {
    if (bounds != none) {
        bounds!.x = 0;
        bounds!.y = 0;
        bounds!.w = 0;
        bounds!.h = 0;
    };
    if (x < 0 || y < 0 || x >= im.w || y >= im.h) { return 0; };
    let old = im.pixel(x, y);
    let replacement = clr.blend(color, old);
    if (replacement == old) { return 0; };
    let stack: [long] = [y * im.w + x];
    let count = 0;
    let x0 = x;
    let x1 = x;
    let y0 = y;
    let y1 = y;
    while (stack.length > 0) {
        let index = stack.pop()!;
        let row = index / im.w;
        let left = index % im.w;
        if (im.pixel(left, row) != old) { continue; };
        let right = left;
        while (left > 0 && im.pixel(left - 1, row) == old) { left -= 1; };
        while (right + 1 < im.w && im.pixel(right + 1, row) == old) { right += 1; };
        replace_span(im, left, right, row, replacement);
        count += right - left + 1;
        if (bounds != none) {
            x0 = math.min(x0, left);
            x1 = math.max(x1, right);
            y0 = math.min(y0, row);
            y1 = math.max(y1, row);
        };
        if (row > 0) { seed_row(im, stack, left, right, row - 1, old); };
        if (row + 1 < im.h) { seed_row(im, stack, left, right, row + 1, old); };
    };
    if (bounds != none) {
        bounds!.x = x0;
        bounds!.y = y0;
        bounds!.w = x1 - x0 + 1;
        bounds!.h = y1 - y0 + 1;
    };
    count
};

/** Composite a source rectangle. Its (sx,sy) maps to (x,y); -1 selects the
source dimension. Self-blits read the original pixels even across overlap. */
def (im: img.Image) blit(source: img.Image, x: long, y: long, sx: long = 0, sy: long = 0, w: long = -1, h: long = -1) -> void {
    let rw = if (w == -1) { source.w } else { w };
    let rh = if (h == -1) { source.h } else { h };
    if (rw <= 0 || rh <= 0 || x >= im.w || y >= im.h || sx >= source.w || sy >= source.h) { return; };
    if (x <= -rw || y <= -rh || sx <= -rw || sy <= -rh) { return; };
    let left = math.max(0, math.max(-x, -sx));
    let top = math.max(0, math.max(-y, -sy));
    let right = math.min(rw, math.min(im.w - x, source.w - sx));
    let bottom = math.min(rh, math.min(im.h - y, source.h - sy));
    if (right <= left || bottom <= top) { return; };
    // Choose the traversal order as for memmove. No snapshot allocation or
    // array identity test needed, even if `source` is an alias of `im`.
    let step = if (y > sy || (y == sy && x > sx)) { -1 } else { 1 };
    let row = if (step > 0) { top } else { bottom - 1 };
    while (row >= top && row < bottom) {
        let col = if (step > 0) { left } else { right - 1 };
        while (col >= left && col < right) {
            over(im, x + col, y + row, source.pixel(sx + col, sy + row));
            col += step;
        };
        row += step;
    };
};
