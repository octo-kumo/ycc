// std/color.y — canonical packed ARGB color (0xAARRGGBB).
// Shared across std.img, std.draw, std.ui and std.tui.

export { Color, rgb, rgba, alpha, red, green, blue, with_alpha, blend, lerp };

/** Packed 32-bit color: `0xAARRGGBB` (`0xFF` = opaque, `0x00` = transparent). */
type Color = long;

def clamp8(v: long) -> long {
    if (v < 0) { 0 } else if (v > 255) { 255 } else { v }
};

/** Pack an opaque RGB color (`AA = 0xFF`). Channels are clamped to `0..255`. */
def rgb(r: long, g: long, b: long) -> Color {
    (255 << 24) | (clamp8(r) << 16) | (clamp8(g) << 8) | clamp8(b)
};

/** Pack an RGBA color as `0xAARRGGBB`. Channels are clamped to `0..255`. */
def rgba(r: long, g: long, b: long, a: long) -> Color {
    (clamp8(a) << 24) | (clamp8(r) << 16) | (clamp8(g) << 8) | clamp8(b)
};

/** Alpha channel (`0..255`). */
def alpha(c: Color) -> long { (c >> 24) & 255 };

/** Red channel (`0..255`). */
def red(c: Color) -> long { (c >> 16) & 255 };

/** Green channel (`0..255`). */
def green(c: Color) -> long { (c >> 8) & 255 };

/** Blue channel (`0..255`). */
def blue(c: Color) -> long { c & 255 };

/** Return `c` with its alpha channel replaced by `a` (clamped to `0..255`). */
def with_alpha(c: Color, a: long) -> Color {
    (clamp8(a) << 24) | (c & 0xffffff)
};

/** Porter-Duff source-over compositing of `src` over `dst`. */
def blend(src: Color, dst: Color) -> Color {
    let sa = alpha(src);
    if (sa >= 255) { return src; };
    if (sa <= 0) { return dst; };
    let da = alpha(dst);
    let inv = 255 - sa;
    let oa = sa + (da * inv + 127) / 255;
    if (oa <= 0) { return 0; };
    let r = (red(src) * sa + (red(dst) * da * inv + 127) / 255 + oa / 2) / oa;
    let g = (green(src) * sa + (green(dst) * da * inv + 127) / 255 + oa / 2) / oa;
    let b = (blue(src) * sa + (blue(dst) * da * inv + 127) / 255 + oa / 2) / oa;
    rgba(r, g, b, oa)
};

/** Linear channel interpolation from `a` to `b` by `t_pct` (`0..100`). */
def lerp(a: Color, b: Color, t_pct: long) -> Color {
    let t = if (t_pct < 0) { 0 } else if (t_pct > 100) { 100 } else { t_pct };
    let inv = 100 - t;
    let oa = (alpha(a) * inv + alpha(b) * t + 50) / 100;
    let r = (red(a) * inv + red(b) * t + 50) / 100;
    let g = (green(a) * inv + green(b) * t + 50) / 100;
    let bl = (blue(a) * inv + blue(b) * t + 50) / 100;
    rgba(r, g, bl, oa)
};
