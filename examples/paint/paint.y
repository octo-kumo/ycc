// paint.y -- Y Paint: a desktop paint program on std.gui, std.img and std.draw.
//
// Six tools -- brush, line, rectangle, oval, paint bucket and eraser -- draw
// with a palette of eighteen colours.  Toolbar buttons and colour swatches are
// hit-tested by the same event loop that handles the mouse on the canvas.
//
// Modes:
//   (none)        interactive paint window
//   --demo PATH   paint the complex demo scene in a window and save PATH
//   --verify PATH check dimensions, colour coverage and the decoded demo pixels
//   --check       compare the displayed canvas and both saved images headlessly
//   --check-live  also require a display and check actual backend readback
//
// The canvas is a fixed 960x600 image; the window lays its chrome and canvas
// out on the 8x16 cell grid of the gui font and re-centres the canvas when the
// window manager resizes it.

import std.gui;
import std.img;
import std.draw;
import { clamp, min, max, abs } from std.math;
import { sha256, hex } from std.crypto;

// SHA-256 over decoded row-major RGBA, captured from the original renderer.
const DEMO_RGBA = "0c5b2d0d2c20ef60c811f348d0ec53bca84b787c20b920c800b94b4223da9665";
const TOOLS_RGBA = "13913f64ad7c2ecfc0fcceef982d49f6e1481c550f7bdab189a19c5f49cdeb64";

const CV_W = 960;
const CV_H = 600;
const WIN_W = 1180;
const WIN_H = 760;

const CANVAS_Y = 72;

const BUTTON_Y = 16;
const BUTTON_W = 80;
const BUTTON_H = 16;
const SWATCH_Y = 40;
const SWATCH_SIZE = 22;

const CHROME_BG = 0x262a33;
const CHROME_PANEL = 0x3a4150;
const CHROME_HI = 0x4aa3ff;
const CHROME_FG = 0xf2f5fa;
const CHROME_MUTED = 0xa7b0c0;
const CANVAS_FRAME = 0x0e1116;

const T_BRUSH = 0;
const T_LINE = 1;
const T_RECT = 2;
const T_OVAL = 3;
const T_FILL = 4;
const T_ERASE = 5;

let BUTTONS: [str] = ["Brush", "Line", "Rect", "Oval", "Fill", "Erase", "Demo", "Save", "Clear"];
let TOOL_NAMES: [str] = ["Brush", "Line", "Rect", "Oval", "Fill", "Erase"];

let PALETTE: [long] = [
    0x000000, 0xffffff, 0x555555, 0xb0b0b0, 0x8b4513, 0xff0000,
    0xff7f00, 0xffd000, 0xffff00, 0x7bd64a, 0x009a3c, 0x00a9a5,
    0x00e5ff, 0x0066ff, 0x1b2a6b, 0x8a2be2, 0xff00ff, 0xff5c8a
];

let TOOL: long = T_BRUSH;
let COLOR_IDX: long = 0;
let COLOR: long = 0x000000;
let BRUSH_R: long = 5;
let OUT_PATH: str = "paint.png";
let MSG: str = "Ready: drag on the canvas, or press d for the demo scene.";
let MOUSE_X: long = -1;
let MOUSE_Y: long = -1;

let DRAGGING: bool = false;
let DRAG_TOOL: long = 0;
let START_CX: long = 0;
let START_CY: long = 0;
let LAST_CX: long = 0;
let LAST_CY: long = 0;
let SNAP: img.Image? = none;
let PREVIEW = false;

let CHECK_FAILS: long = 0;

def button_x(i: long) -> long { 16 + i * 88 };
def swatch_x(i: long) -> long { 16 + i * 28 };
def canvas_origin_x(w: gui.Window) -> long {
    if (w.width >= CV_W + 20) { (w.width - CV_W) / 2 } else { 0 }
};

def in_rect(x: long, y: long, rx: long, ry: long, rw: long, rh: long) -> bool {
    x >= rx && y >= ry && x < rx + rw && y < ry + rh
};

def new_canvas() -> img.Image {
    let im = img.new_image(CV_W, CV_H);
    im.fill(0xffffffff);
    im
};

// ------------------------------------------------------------ demo scene ----

def cloud_blob(im: img.Image, cx: long, cy: long, k: long, c: long) -> void {
    im.fill_ellipse(cx, cy, 110 * k / 100, 34 * k / 100, c);
    im.fill_ellipse(cx - 62 * k / 100, cy + 14 * k / 100, 70 * k / 100, 26 * k / 100, c);
    im.fill_ellipse(cx + 58 * k / 100, cy + 16 * k / 100, 78 * k / 100, 28 * k / 100, c);
    im.fill_ellipse(cx - 8 * k / 100, cy - 22 * k / 100, 62 * k / 100, 34 * k / 100, c);
};

def cloud(im: img.Image, cx: long, cy: long, k: long) -> void {
    cloud_blob(im, cx, cy + 8 * k / 100, k, 0xd6e6f5ff);
    cloud_blob(im, cx, cy, k, 0xffffffff);
};

def house_window(im: img.Image, x0: long, y0: long, x1: long, y1: long) -> void {
    let w = x1 - x0 + 1;
    let h = y1 - y0 + 1;
    im.fill_rect(x0, y0, w, h, 0x9ad9f0ff);
    // a lighter glass band and a diagonal glint
    im.fill_rect(x0 + 4, y0 + 4, w - 8, 13, 0xb9e8faff);
    im.line(x0 + 10, y1 - 8, x1 - 12, y0 + 8, 0xe8f7ffff, 3);
    im.rect(x0, y0, w, h, 0x4a2a18ff, 4);
    let mx = (x0 + x1) / 2;
    let my = (y0 + y1) / 2;
    im.fill_rect(mx - 2, y0 + 2, 5, h - 4, 0x4a2a18ff);
    im.fill_rect(x0 + 2, my - 2, w - 4, 5, 0x4a2a18ff);
    // sill and a flower box
    im.fill_rect(x0 - 6, y1 + 2, w + 12, 7, 0xd9c49cff);
    im.fill_rect(x0 - 4, y1 + 10, w + 8, 13, 0x7a4a2bff);
    im.fill_ellipse(x0 + 12, y1 + 9, 12, 7, 0x3f9a4cff);
    im.fill_ellipse(mx, y1 + 8, 15, 8, 0x4dae5aff);
    im.fill_ellipse(x1 - 12, y1 + 9, 12, 7, 0x3f9a4cff);
    im.fill_circle(x0 + 10, y1 + 7, 3, 0xff5c8aff);
    im.fill_circle(mx - 4, y1 + 6, 3, 0xffd23fff);
    im.fill_circle(x1 - 10, y1 + 7, 3, 0xff7f00ff);
};

def flower(im: img.Image, x: long, y: long, petal: long, sz: long, stem_to: long) -> void {
    im.line(x, y + sz, x - 2, stem_to, 0x2f7d3bff, 3);
    im.fill_ellipse(x - 8, y + sz + (stem_to - y) / 3, 7, 4, 0x3f9a4cff);
    im.fill_ellipse(x + 7, y + sz + (stem_to - y) / 2, 7, 4, 0x3f9a4cff);
    let p = sz + 3;
    im.fill_circle(x, y - p, sz, petal);
    im.fill_circle(x + p, y, sz, petal);
    im.fill_circle(x - p, y, sz, petal);
    im.fill_circle(x + (p * 3) / 4, y + (p * 3) / 4, sz, petal);
    im.fill_circle(x - (p * 3) / 4, y + (p * 3) / 4, sz, petal);
    im.fill_circle(x, y, sz - 1, 0xffd23fff);
    im.fill_circle(x, y, sz - 3, 0xffe98aff);
};

def paint_scene(im: img.Image) -> void {
    // sky
    im.gradient_v(0, 0, im.w, 390, 0x2456a6ff, 0xbfe6fbff);

    // sun: rays then concentric discs
    let sx = 805;
    let sy = 105;
    let rdx: [long; 12] = [100, 87, 50, 0, -50, -87, -100, -87, -50, 0, 50, 87];
    let rdy: [long; 12] = [0, 50, 87, 100, 87, 50, 0, -50, -87, -100, -87, -50];
    let ri = 0;
    while (ri < 12) {
        let x0 = sx + (rdx[ri] * 92) / 100;
        let y0 = sy + (rdy[ri] * 92) / 100;
        let x1 = sx + (rdx[ri] * 124) / 100;
        let y1 = sy + (rdy[ri] * 124) / 100;
        im.line(x0, y0, x1, y1, 0xffcf4aff, 6);
        ri += 1;
    };
    im.fill_circle(sx, sy, 86, 0xffe7a3ff);
    im.fill_circle(sx, sy, 68, 0xffd35cff);
    im.fill_circle(sx, sy, 52, 0xffbe2fff);
    im.fill_circle(sx, sy, 38, 0xfff3b5ff);

    // clouds
    cloud(im, 150, 95, 100);
    cloud(im, 390, 72, 75);
    cloud(im, 625, 150, 65);

    // birds
    im.line(240, 138, 250, 146, 0x1b2a41ff, 3);
    im.line(250, 146, 260, 138, 0x1b2a41ff, 3);
    im.line(274, 118, 282, 124, 0x1b2a41ff, 3);
    im.line(282, 124, 290, 118, 0x1b2a41ff, 3);
    im.line(672, 72, 681, 79, 0x1b2a41ff, 3);
    im.line(681, 79, 690, 72, 0x1b2a41ff, 3);

    // distant hills (drawn before the ground covers their lower halves)
    im.fill_ellipse(140, 392, 300, 72, 0x6aa87aff);
    im.fill_ellipse(480, 392, 340, 58, 0x5b9b6aff);
    im.fill_ellipse(880, 392, 260, 86, 0x66a473ff);

    // ground
    im.fill_rect(0, 390, im.w, im.h - 390, 0x4ea457ff);
    im.fill_ellipse(120, 620, 420, 170, 0x479b50ff);
    im.fill_ellipse(820, 620, 460, 150, 0x429448ff);

    // grass blades
    let gi = 0;
    while (gi < 520) {
        let gx = (gi * 197 + 37) % 960;
        let gy = 396 + ((gi * 71 + 13) % 198);
        let gh = 3 + ((gi * 13) % 7);
        let lean = ((gi * 7) % 5) - 2;
        let gc = 0x63bd66ff;
        if ((gi % 3) == 0) { gc = 0x2f7d3bff; } else if ((gi % 3) == 2) { gc = 0x74c977ff; };
        im.line(gx, gy, gx + lean, gy - gh, gc, 2);
        gi += 1;
    };

    // picket fence on the left
    let fx = 40;
    while (fx <= 292) {
        im.fill_rect(fx, 352, 11, 67, 0xf2ead8ff);
        im.fill_rect(fx + 7, 352, 4, 67, 0xd6cab0ff);
        fx += 42;
    };
    im.fill_rect(40, 368, 263, 8, 0xece2ccff);
    im.fill_rect(40, 398, 263, 8, 0xece2ccff);

    // garden path from the door
    im.fill_trapezoid(437, 46, 395, 170, 390, im.h - 1, 0xd8b88aff);
    im.fill_ellipse(455, 428, 18, 8, 0xe9d3adff);
    im.fill_ellipse(462, 470, 20, 9, 0xe9d3adff);
    im.fill_ellipse(470, 518, 23, 10, 0xe9d3adff);
    im.fill_ellipse(478, 568, 26, 11, 0xe9d3adff);

    // house: chimney, walls, roof, door, windows
    im.fill_rect(548, 196, 33, 55, 0x8a4b3cff);
    im.fill_rect(548, 210, 33, 4, 0x743a2eff);
    im.fill_rect(548, 224, 33, 4, 0x743a2eff);
    im.fill_rect(548, 238, 33, 4, 0x743a2eff);
    im.fill_rect(544, 192, 41, 9, 0x6d3429ff);

    im.fill_rect(330, 280, 281, 111, 0xf0dcb8ff);
    im.fill_rect(588, 280, 23, 111, 0xdcc59cff);
    im.fill_rect(332, 302, 277, 3, 0xdcc59cff);
    im.fill_rect(332, 324, 277, 3, 0xdcc59cff);
    im.fill_rect(332, 346, 277, 3, 0xdcc59cff);
    im.fill_rect(332, 368, 277, 3, 0xdcc59cff);
    im.fill_rect(326, 378, 289, 13, 0x9c9082ff);
    im.fill_rect(326, 378, 289, 3, 0x857a6eff);

    // roof (two facets) and eave
    im.fill_triangle(292, 284, 470, 188, 648, 284, 0xa63b2eff);
    im.fill_triangle(470, 188, 648, 284, 470, 284, 0x8c2f25ff);
    im.fill_rect(288, 280, 365, 9, 0x74271fff);
    im.line(292, 284, 470, 188, 0x5c1e18ff, 5);
    im.line(470, 188, 648, 284, 0x5c1e18ff, 5);

    // chimney smoke
    im.fill_ellipse(556, 168, 16, 12, 0xe3e3e3ff);
    im.fill_ellipse(544, 146, 20, 15, 0xd6d6d6ff);
    im.fill_ellipse(528, 122, 25, 18, 0xc8c8c8ff);
    im.fill_ellipse(508, 98, 30, 21, 0xbdbdbdff);

    // door
    im.fill_rect(436, 316, 51, 75, 0x6a3f26ff);
    im.rect(432, 312, 59, 79, 0x4a2a18ff, 3);
    im.rect(444, 326, 35, 27, 0x7d4d30ff, 2);
    im.rect(444, 358, 35, 25, 0x7d4d30ff, 2);
    im.fill_circle(479, 354, 4, 0xffcc33ff);
    im.fill_rect(428, 388, 67, 7, 0x8c8275ff);

    // windows with flower boxes
    house_window(im, 350, 306, 412, 356);
    house_window(im, 518, 306, 580, 356);

    // bushes at the corners of the house
    im.fill_ellipse(318, 376, 36, 24, 0x3e8e46ff);
    im.fill_ellipse(300, 382, 30, 20, 0x357e3cff);
    im.fill_ellipse(310, 368, 16, 10, 0x5fbd63ff);
    im.fill_ellipse(622, 376, 36, 24, 0x3e8e46ff);
    im.fill_ellipse(640, 382, 30, 20, 0x357e3cff);
    im.fill_ellipse(630, 368, 16, 10, 0x5fbd63ff);

    // tree: trunk, roots, branches, canopy, leaf texture
    im.fill_rect(760, 300, 41, 93, 0x6b4423ff);
    im.fill_rect(786, 300, 15, 93, 0x55351bff);
    im.fill_ellipse(780, 390, 42, 12, 0x5a3a1eff);
    im.line(780, 332, 740, 295, 0x5a3a1eff, 9);
    im.line(780, 342, 825, 300, 0x5a3a1eff, 8);
    im.fill_ellipse(780, 265, 105, 78, 0x2e7d3fff);
    im.fill_ellipse(720, 270, 60, 52, 0x2e7d3fff);
    im.fill_ellipse(845, 268, 62, 55, 0x2e7d3fff);
    im.fill_ellipse(750, 240, 66, 52, 0x3d9a4cff);
    im.fill_ellipse(815, 235, 70, 55, 0x3d9a4cff);
    im.fill_ellipse(782, 215, 62, 46, 0x4dae5aff);
    im.fill_ellipse(752, 230, 30, 22, 0x6ec96fff);
    im.fill_ellipse(810, 222, 34, 24, 0x79d177ff);
    let li = 0;
    while (li < 140) {
        let lx = 670 + ((li * 53 + 11) % 220);
        let ly = 185 + ((li * 29 + 7) % 140);
        if (draw.in_ellipse(780, 255, 100, 74, lx, ly)) {
            let lc = 0x3f9a4cff;
            if ((li % 4) == 0) { lc = 0x256b32ff; }
            else if ((li % 4) == 1) { lc = 0x59b85cff; }
            else if ((li % 4) == 2) { lc = 0x85d982ff; };
            im.fill_circle(lx, ly, 2 + (li % 3), lc);
        };
        li += 1;
    };

    // foreground flowers
    flower(im, 70, 500, 0xff4d6dff, 7, 585);
    flower(im, 140, 545, 0xffd23fff, 8, 595);
    flower(im, 205, 485, 0xffffffff, 6, 570);
    flower(im, 270, 560, 0xb266ffff, 8, 598);
    flower(im, 320, 520, 0xff8c42ff, 7, 590);
    flower(im, 635, 505, 0xff6699ff, 7, 588);
    flower(im, 690, 555, 0xffd23fff, 8, 598);
    flower(im, 855, 500, 0xff4d6dff, 7, 585);
    flower(im, 915, 548, 0xffffffff, 8, 598);
    flower(im, 880, 455, 0xb266ffff, 6, 540);
    flower(im, 112, 455, 0xff8c42ff, 6, 540);
    flower(im, 650, 462, 0xffffffff, 6, 548);
    flower(im, 340, 570, 0xff4d6dff, 7, 598);
    flower(im, 820, 575, 0xffd23fff, 7, 598);
};

// ------------------------------------------------------------- verification ----

def expect(name: str, ok: bool) -> long {
    if (!ok) {
        eprint("FAIL: " + name + "\n");
        1
    } else {
        0
    }
};

def verify_scene(im: img.Image, verbose: bool) -> long {
    if (im.w != CV_W || im.h != CV_H) {
        eprint("FAIL: image is " + im.w as str + "x" + im.h as str + ", expected " + CV_W as str + "x" + CV_H as str + "\n");
        return 1;
    };
    let nonwhite = 0;
    let sky_blue = 0;
    let greens = 0;
    let yellows = 0;
    let whites = 0;
    let reds = 0;
    let creams = 0;
    let browns = 0;
    let pinks = 0;
    let greys = 0;
    let sun_region = 0;
    let roof_region = 0;
    let wall_region = 0;
    let window_region = 0;
    let tree_region = 0;
    let ground_region = 0;
    let sky_region = 0;
    let y = 0;
    while (y < im.h) {
        let x = 0;
        while (x < im.w) {
            let c = im.pixel(x, y) >> 8;
            let r = (c >> 16) & 255;
            let g = (c >> 8) & 255;
            let b = c & 255;
            let is_blue = b > r + 30 && b > g && g > r;
            let is_green = g > r + 20 && g > b + 20 && g > 80;
            let is_yellow = r > 220 && g > 160 && b < 200 && r >= g && g > b;
            let is_cream = r > 190 && g > 160 && b > 110 && r > b + 20;
            let is_red = r > g + 40 && r > b + 40 && r > 120;
            let is_cyan = b > r + 30 && g > r + 20 && b > 180 && g > 180;
            if (c != 0xffffff) { nonwhite += 1; };
            if (is_blue) { sky_blue += 1; };
            if (is_green) { greens += 1; };
            if (is_yellow) { yellows += 1; };
            if (r > 235 && g > 235 && b > 235) { whites += 1; };
            if (is_red) { reds += 1; };
            if (is_cream) { creams += 1; };
            if (r > g && g > b && r > 60 && r < 200 && b < 120) { browns += 1; };
            if (r > 140 && b > 100 && g < 140) { pinks += 1; };
            if (r == g && g == b && r > 100 && r < 235) { greys += 1; };
            if (x >= 760 && x <= 850 && y >= 60 && y <= 150 && is_yellow) { sun_region += 1; };
            if (x >= 300 && x <= 640 && y >= 190 && y <= 280 && is_red) { roof_region += 1; };
            if (x >= 330 && x <= 610 && y >= 280 && y <= 390 && is_cream) { wall_region += 1; };
            if (x >= 518 && x <= 580 && y >= 306 && y <= 356 && is_cyan) { window_region += 1; };
            if (x >= 670 && x <= 870 && y >= 180 && y <= 390 && is_green) { tree_region += 1; };
            if (y >= 390 && is_green) { ground_region += 1; };
            if (y <= 200 && is_blue) { sky_region += 1; };
            x += 1;
        };
        y += 1;
    };
    let seen: {long => long} = {};
    let distinct = 0;
    y = 0;
    while (y < im.h) {
        let x = 0;
        while (x < im.w) {
            let c = im.pixel(x, y) >> 8;
            if (seen[c] == none) {
                seen[c] = 1;
                distinct += 1;
            };
            x += 5;
        };
        y += 3;
    };
    if (verbose) {
        println("paint verify: " + im.w as str + "x" + im.h as str
            + " distinct " + distinct as str
            + " nonwhite " + nonwhite as str
            + " sky " + sky_blue as str
            + " green " + greens as str
            + " yellow " + yellows as str
            + " white " + whites as str
            + " red " + reds as str
            + " cream " + creams as str
            + " brown " + browns as str
            + " pink " + pinks as str
            + " grey " + greys as str);
        println("paint verify: regions sun " + sun_region as str
            + " roof " + roof_region as str
            + " wall " + wall_region as str
            + " window " + window_region as str
            + " tree " + tree_region as str
            + " ground " + ground_region as str
            + " sky " + sky_region as str);
    };
    let fails = 0;
    fails += expect("at least 24 distinct sampled colours", distinct >= 24);
    fails += expect("at least 500000 non-white pixels", nonwhite > 500000);
    fails += expect("sky blue coverage", sky_blue > 100000);
    fails += expect("green ground/tree coverage", greens > 80000);
    fails += expect("yellow sun/flower coverage", yellows > 3000);
    fails += expect("white cloud coverage", whites > 3000);
    fails += expect("red roof coverage", reds > 3000);
    fails += expect("cream wall coverage", creams > 5000);
    fails += expect("brown wood/door coverage", browns > 1500);
    fails += expect("pink/purple flower coverage", pinks > 100);
    fails += expect("grey smoke coverage", greys > 500);
    fails += expect("sun region", sun_region > 1500);
    fails += expect("roof region", roof_region > 2000);
    fails += expect("wall region", wall_region > 5000);
    fails += expect("window glass region", window_region > 500);
    fails += expect("tree region", tree_region > 4000);
    fails += expect("ground region", ground_region > 80000);
    fails += expect("sky region", sky_region > 50000);
    fails
};

def verify_png(path: str, verbose: bool) -> long {
    let loaded = img.load(path);
    if (loaded == none) {
        eprint("FAIL: cannot load PNG " + path + "\n");
        return 1;
    };
    let fails = verify_scene(loaded!, verbose);
    if (fails == 0) {
        fails += expect("decoded demo matches original RGBA pixels", hex(sha256(loaded!.px)) == DEMO_RGBA);
    };
    if (fails == 0) {
        println("paint verify: " + path + " ok");
    } else {
        eprint("paint verify: " + path + " FAILED (" + fails as str + ")\n");
    };
    fails
};

// ------------------------------------------------------------- UI geometry ----

def pos_text(w: gui.Window) -> str {
    let cx = MOUSE_X - canvas_origin_x(w);
    let cy = MOUSE_Y - CANVAS_Y;
    let where = "outside canvas";
    if (cx >= 0 && cx < CV_W && cy >= 0 && cy < CV_H) {
        where = "(" + cx as str + ", " + cy as str + ")";
    };
    let tn = TOOL_NAMES[TOOL];
    "pos " + where + "   tool " + tn + "   color #" + f"{COLOR:06x}" + "   brush " + BRUSH_R as str
};

def render_toolbar(w: gui.Window) -> void {
    gui.fill(w, 0, BUTTON_Y, w.width, 48, CHROME_BG);

    let i = 0;
    while (i < 9) {
        let bx = button_x(i);
        let bg = CHROME_PANEL;
        let fg = CHROME_FG;
        if (i < 6 && i == TOOL) {
            bg = CHROME_HI;
            fg = 0x07121f;
        };
        gui.fill(w, bx, BUTTON_Y, BUTTON_W, BUTTON_H, bg);
        let label = BUTTONS[i];
        let off = (10 - len(label)) / 2;
        gui.text(w, bx / 8 + off, 1, label, fg, bg);
        i += 1;
    };

    i = 0;
    while (i < 18) {
        let sx = swatch_x(i);
        if (i == COLOR_IDX) {
            gui.fill(w, sx - 2, SWATCH_Y - 2, 26, 26, 0xffffff);
        };
        gui.fill(w, sx, SWATCH_Y, SWATCH_SIZE, SWATCH_SIZE, PALETTE[i]);
        i += 1;
    };
    let tn = TOOL_NAMES[TOOL];
    gui.text(w, 72, 3, "active color #" + f"{COLOR:06x}" + "   tool " + tn + "   brush radius " + BRUSH_R as str, CHROME_FG, CHROME_BG);
};

def render_status(w: gui.Window, message: bool) -> void {
    gui.fill(w, 16, 688, w.width, if (message) { 32 } else { 16 }, CHROME_BG);
    gui.text(w, 2, 43, pos_text(w), CHROME_MUTED, CHROME_BG);
    if (message) { gui.text(w, 2, 44, MSG, CHROME_FG, CHROME_BG); };
};

def render(w: gui.Window, canvas: img.Image) -> void {
    gui.clear(w, CHROME_BG);
    gui.text(w, 2, 0, "Y Paint  -  drawn with std.draw, saved with std.img", CHROME_MUTED, CHROME_BG);
    render_toolbar(w);
    let ox = canvas_origin_x(w);
    gui.fill(w, ox - 4, CANVAS_Y - 4, CV_W + 8, CV_H + 8, CANVAS_FRAME);
    w.blit_image(canvas, ox, CANVAS_Y);
    render_status(w, true);
    gui.text(w, 2, 45, "keys: b brush  l line  r rect  o oval  f fill  x erase  d demo  c clear  s save  [ ] brush  q quit", CHROME_MUTED, CHROME_BG);
    gui.present(w);
};

// ------------------------------------------------------------- edit actions ----

def save_with_message(w: gui.Window, canvas: img.Image) -> void {
    if (canvas.save(OUT_PATH)) {
        MSG = "saved PNG: " + OUT_PATH;
        gui.set_title(w, "Y Paint - " + OUT_PATH);
    } else {
        MSG = "save FAILED: " + OUT_PATH;
    };
};

// Source clipping in blit_image and restore keeps strokes correct at the edges.
def update_stroke(w: gui.Window, canvas: img.Image, cx: long, cy: long) -> void {
    let px = clamp(cx, 0, CV_W - 1);
    let py = clamp(cy, 0, CV_H - 1);
    let ink = (COLOR << 8) | 255;
    let ox = canvas_origin_x(w);
    if (DRAG_TOOL == T_BRUSH || DRAG_TOOL == T_ERASE) {
        let r = BRUSH_R;
        if (DRAG_TOOL == T_ERASE) { r += 5; ink = 0xffffffff; };
        canvas.line(LAST_CX, LAST_CY, px, py, ink, width: 2 * r + 1);
        let x = min(LAST_CX, px) - r;
        let y = min(LAST_CY, py) - r;
        w.blit_image(canvas, ox + x, CANVAS_Y + y, x, y, abs(px - LAST_CX) + 2 * r + 1, abs(py - LAST_CY) + 2 * r + 1);
    } else {
        // Erase the previous preview, then save only the new preview's bounds.
        // Publish the union: the cursor can move back or cross the anchor.
        let snap: img.Image = SNAP!;
        let x = min(START_CX, px);
        let y = min(START_CY, py);
        let dx = abs(px - START_CX);
        let dy = abs(py - START_CY);
        if (PREVIEW) {
            canvas.restore(snap, min(START_CX, LAST_CX) - 1, min(START_CY, LAST_CY) - 1,
                abs(LAST_CX - START_CX) + 3, abs(LAST_CY - START_CY) + 3);
        };
        snap.restore(canvas, x - 1, y - 1, dx + 3, dy + 3);
        if (DRAG_TOOL == T_LINE) {
            canvas.line(START_CX, START_CY, px, py, ink, width: 3);
        } else if (DRAG_TOOL == T_RECT) {
            canvas.rect(x, y, dx + 1, dy + 1, ink, 3);
        } else {
            canvas.ellipse(x + dx / 2, y + dy / 2, dx / 2, dy / 2, ink, 3);
        };
        let left = min(x, LAST_CX) - 1;
        let top = min(y, LAST_CY) - 1;
        w.blit_image(canvas, ox + left, CANVAS_Y + top, left, top,
            max(x + dx, LAST_CX) + 2 - left, max(y + dy, LAST_CY) + 2 - top);
        PREVIEW = true;
    };
    LAST_CX = px;
    LAST_CY = py;
};

def begin_stroke(w: gui.Window, canvas: img.Image, cx: long, cy: long) -> void {
    DRAG_TOOL = TOOL;
    DRAGGING = TOOL != T_FILL;
    START_CX = cx;
    START_CY = cy;
    LAST_CX = cx;
    LAST_CY = cy;
    if (TOOL == T_FILL) {
        let b: draw.Bounds = { x: 0, y: 0, w: 0, h: 0 };
        let n = canvas.flood_fill(cx, cy, (COLOR << 8) | 255, b);
        w.blit_image(canvas, canvas_origin_x(w) + b.x, CANVAS_Y + b.y, b.x, b.y, b.w, b.h);
        MSG = "filled " + n as str + " pixels with #" + f"{COLOR:06x}";
    } else if (TOOL == T_BRUSH || TOOL == T_ERASE) {
        update_stroke(w, canvas, cx, cy);
        MSG = if (TOOL == T_BRUSH) { "painting with the brush" } else { "erasing" };
    } else {
        if (SNAP == none) { SNAP = some(img.new_image(CV_W, CV_H)); };
        PREVIEW = false;
        MSG = "dragging " + TOOL_NAMES[TOOL] + "...";
    };
};

def finish_stroke(w: gui.Window, canvas: img.Image, cx: long, cy: long) -> void {
    if (!DRAGGING) { return; };
    if (DRAG_TOOL == T_BRUSH) {
        MSG = "brush stroke done";
    } else if (DRAG_TOOL == T_ERASE) {
        MSG = "erased";
    } else {
        if (!PREVIEW || LAST_CX != cx || LAST_CY != cy) { update_stroke(w, canvas, cx, cy); };
        MSG = TOOL_NAMES[DRAG_TOOL] + " drawn";
    };
    DRAGGING = false;
};

def replace_canvas(w: gui.Window, canvas: img.Image, demo: bool) -> void {
    DRAGGING = false;
    if (demo) {
        paint_scene(canvas);
        MSG = "painted the demo scene: sky, sun, clouds, hills, grass, fence, path, house, tree, flowers";
    } else {
        canvas.fill(0xffffffff);
        MSG = "cleared canvas";
    };
    w.blit_image(canvas, canvas_origin_x(w), CANVAS_Y);
};

def handle_button_down(w: gui.Window, canvas: img.Image, x: long, y: long) -> void {
    let i = 0;
    while (i < 9) {
        if (in_rect(x, y, button_x(i), BUTTON_Y, BUTTON_W, BUTTON_H)) {
            if (i < 6) {
                TOOL = i;
                MSG = "tool: " + TOOL_NAMES[TOOL];
            } else if (i == 7) {
                save_with_message(w, canvas);
            } else {
                replace_canvas(w, canvas, i == 6);
            };
            return;
        };
        i += 1;
    };
    i = 0;
    while (i < 18) {
        if (in_rect(x, y, swatch_x(i) - 2, SWATCH_Y - 2, 26, 26)) {
            COLOR_IDX = i;
            COLOR = PALETTE[i];
            return;
        };
        i += 1;
    };
    let cx = x - canvas_origin_x(w);
    let cy = y - CANVAS_Y;
    if (cx >= 0 && cx < CV_W && cy >= 0 && cy < CV_H) {
        begin_stroke(w, canvas, cx, cy);
    };
};

def handle_char(w: gui.Window, canvas: img.Image, raw: long) -> void {
    let c = raw;
    if (c >= 65 && c <= 90) { c += 32; };
    if (c == 98) { TOOL = T_BRUSH; }
    else if (c == 108) { TOOL = T_LINE; }
    else if (c == 114) { TOOL = T_RECT; }
    else if (c == 111) { TOOL = T_OVAL; }
    else if (c == 102) { TOOL = T_FILL; }
    else if (c == 120) { TOOL = T_ERASE; }
    else if (c >= 49 && c <= 54) { TOOL = c - 49; }
    else if (c == 100 || c == 99) { replace_canvas(w, canvas, c == 100); return; }
    else if (c == 115 || c == 19) { save_with_message(w, canvas); return; }
    else if (c == 113) { gui.close(w); return; }
    else if (c == 91 || c == 45 || c == 93 || c == 61) {
        let delta = if (c == 91 || c == 45) { -1 } else { 1 };
        BRUSH_R = clamp(BRUSH_R + delta, 2, 24);
        MSG = "brush radius " + BRUSH_R as str;
        return;
    } else { return; };
    MSG = "tool: " + TOOL_NAMES[TOOL];
};

def pump(w: gui.Window, canvas: img.Image) -> void {
    let tool = TOOL;
    let radius = BRUSH_R;
    let color = COLOR_IDX;
    let message = MSG;
    let mx = MOUSE_X;
    let my = MOUSE_Y;
    let resized = false;
    while (w.alive) {
        let next = w.poll();
        if (next == none) { break; };
        match next! {
            gui.Button b => {
                MOUSE_X = b.x;
                MOUSE_Y = b.y;
                if (b.button == gui.BTN_LEFT) {
                    if (b.down) {
                        handle_button_down(w, canvas, b.x, b.y);
                    } else {
                        finish_stroke(w, canvas, b.x - canvas_origin_x(w), b.y - CANVAS_Y);
                    };
                };
            },
            gui.Move m => {
                MOUSE_X = m.x;
                MOUSE_Y = m.y;
                if (DRAGGING) {
                    update_stroke(w, canvas, m.x - canvas_origin_x(w), m.y - CANVAS_Y);
                };
            },
            gui.Character ch => { handle_char(w, canvas, ch.codepoint); },
            gui.Key k => {
                if (k.down && (k.mods & gui.MOD_CTRL) != 0 && k.key == 83) { save_with_message(w, canvas); };
            },
            gui.Resize => { resized = true; },
            gui.Close => { gui.close(w); },
            _ => {}
        };
    };
    if (!w.alive) { return; };
    if (resized) { render(w, canvas); return; };

    // Present disjoint regions separately: the backend merges pending bounds.
    gui.present(w);
    let changed = tool != TOOL || radius != BRUSH_R || color != COLOR_IDX;
    if (changed) {
        render_toolbar(w);
        gui.present(w);
    };
    if (changed || message != MSG || mx != MOUSE_X || my != MOUSE_Y) {
        render_status(w, message != MSG);
        gui.present(w);
    };
};

// ------------------------------------------------------------- self-testing ----

def ck(name: str, ok: bool) -> void {
    if (!ok) {
        CHECK_FAILS += 1;
        eprint("FAIL: " + name + "\n");
    };
};

def check_display(w: gui.Window, canvas: img.Image) -> void {
    ck("no unpresented edits", w.dx0 == w.dx1);
    let shown = w.to_image();
    let ox = canvas_origin_x(w);
    for y in 0..CV_H {
        for x in 0..CV_W {
            if (shown.pixel(ox + x, CANVAS_Y + y) != canvas.pixel(x, y)) {
                ck("displayed canvas differs at " + x as str + "," + y as str, false);
                return;
            };
        };
    };
    // Do not force another present: it could mask a stale or missing update.
    if (gui.backend(w) != gui.HEADLESS) {
        let rb = gui.read_back(w);
        ck("server pixels match client after present",
            rb != none && gui.checksum_of(rb!, w.width * w.height) == gui.checksum(w));
    };
};

def inject_click(w: gui.Window, canvas: img.Image, x: long, y: long) -> void {
    w.inject({ x: x, y: y, button: gui.BTN_LEFT, down: true });
    w.inject({ x: x, y: y, button: gui.BTN_LEFT, down: false });
    pump(w, canvas);
};

def inject_drag(w: gui.Window, canvas: img.Image, x0: long, y0: long, x1: long, y1: long) -> void {
    w.inject({ x: x0, y: y0, button: gui.BTN_LEFT, down: true });
    if (TOOL == T_LINE || TOOL == T_RECT || TOOL == T_OVAL) {
        // Cross the anchor and shrink the preview; no ghost may remain.
        w.inject({ x: x0 - 30, y: y0 - 40, buttons: gui.BTN_LEFT });
        pump(w, canvas);
        let edge = if (TOOL == T_OVAL) { x0 - 15 } else { x0 - 30 };
        ck("preview before release", gui.pixel(w, edge, y0 - 40) == COLOR);
        check_display(w, canvas);
    };
    let steps = 8;
    let k = 1;
    while (k <= steps) {
        let x = x0 + ((x1 - x0) * k) / steps;
        let y = y0 + ((y1 - y0) * k) / steps;
        w.inject({ x: x, y: y, buttons: gui.BTN_LEFT });
        k += 1;
    };
    w.inject({ x: x1, y: y1, button: gui.BTN_LEFT, down: false });
    pump(w, canvas);
    check_display(w, canvas);
};

def tools_path_of(path: str) -> str {
    if (path.lower().ends_with(".png") && len(path) > 4) {
        path[0:len(path) - 4] + "-tools.png"
    } else {
        path + "-tools.png"
    }
};

def selftest_tools(w: gui.Window, canvas: img.Image, save_path: str) -> void {
    OUT_PATH = save_path;
    let ox = canvas_origin_x(w);
    let oy = CANVAS_Y;
    render(w, canvas);

    // 1. red brush stroke
    inject_click(w, canvas, swatch_x(5) + 11, SWATCH_Y + 11);
    inject_click(w, canvas, button_x(0) + 40, BUTTON_Y + 8);
    inject_drag(w, canvas, ox + 80, oy + 100, ox + 280, oy + 100);
    ck("brush stroke is red", canvas.pixel(180, 100) == 0xff0000ff);
    ck("brush start is red", canvas.pixel(80, 100) == 0xff0000ff);

    // 2. blue line
    inject_click(w, canvas, swatch_x(13) + 11, SWATCH_Y + 11);
    inject_click(w, canvas, button_x(1) + 40, BUTTON_Y + 8);
    inject_drag(w, canvas, ox + 100, oy + 180, ox + 300, oy + 180);
    ck("line tool is blue", canvas.pixel(200, 180) == 0x0066ffff);

    // 3. green rectangle outline
    inject_click(w, canvas, swatch_x(10) + 11, SWATCH_Y + 11);
    inject_click(w, canvas, button_x(2) + 40, BUTTON_Y + 8);
    inject_drag(w, canvas, ox + 400, oy + 100, ox + 560, oy + 220);
    ck("rect corner is green", canvas.pixel(400, 100) == 0x009a3cff);
    ck("rect edge is green", canvas.pixel(559, 160) == 0x009a3cff);
    ck("rect interior is white", canvas.pixel(480, 160) == 0xffffffff);

    // 4. orange oval outline
    inject_click(w, canvas, swatch_x(6) + 11, SWATCH_Y + 11);
    inject_click(w, canvas, button_x(3) + 40, BUTTON_Y + 8);
    inject_drag(w, canvas, ox + 620, oy + 100, ox + 800, oy + 220);
    ck("oval top is orange", canvas.pixel(710, 100) == 0xff7f00ff);
    ck("oval interior is white", canvas.pixel(710, 160) == 0xffffffff);

    // 5. purple paint bucket inside the rectangle
    inject_click(w, canvas, swatch_x(15) + 11, SWATCH_Y + 11);
    inject_click(w, canvas, button_x(4) + 40, BUTTON_Y + 8);
    inject_click(w, canvas, ox + 480, oy + 160);
    ck("bucket fills rect interior purple", canvas.pixel(500, 180) == 0x8a2be2ff);
    ck("bucket does not leak outside rect", canvas.pixel(360, 300) == 0xffffffff);
    check_display(w, canvas);

    // 6. eraser over the fill
    inject_click(w, canvas, button_x(5) + 40, BUTTON_Y + 8);
    inject_drag(w, canvas, ox + 450, oy + 150, ox + 520, oy + 150);
    ck("eraser restores white", canvas.pixel(485, 150) == 0xffffffff);

    // 7. Save button writes a PNG readable with std/img
    inject_click(w, canvas, button_x(7) + 40, BUTTON_Y + 8);
    ck("Save reports success", MSG == "saved PNG: " + save_path);
    let loaded = img.load(save_path);
    ck("Save writes a loadable PNG", loaded != none && loaded!.w == CV_W && loaded!.h == CV_H);
    if (loaded != none) {
        ck("decoded tools match original RGBA pixels", hex(sha256(loaded!.px)) == TOOLS_RGBA);
    };

    // 8. Clear button
    inject_click(w, canvas, button_x(8) + 40, BUTTON_Y + 8);
    ck("Clear button empties the canvas", canvas.pixel(10, 10) == 0xffffffff && canvas.pixel(500, 180) == 0xffffffff);
    check_display(w, canvas);

    // 9. Demo button paints the complex scene
    inject_click(w, canvas, button_x(6) + 40, BUTTON_Y + 8);
    CHECK_FAILS += verify_scene(canvas, false);
    check_display(w, canvas);

    // 10. Every swatch, keyboard shortcuts and an edge-clipped stroke.
    for i in 0..18 {
        inject_click(w, canvas, swatch_x(i) + 11, SWATCH_Y + 11);
        ck("palette " + i as str, COLOR_IDX == i && COLOR == PALETTE[i]);
    };
    w.inject({ codepoint: 108, mods: 0 });
    w.inject({ codepoint: 93, mods: 0 });
    pump(w, canvas);
    ck("key 'l' selects Line and ']' grows the brush", TOOL == T_LINE && BRUSH_R == 6);
    w.inject({ codepoint: 49, mods: 0 });
    w.inject({ codepoint: 91, mods: 0 });
    w.inject({ codepoint: 99, mods: 0 });
    pump(w, canvas);
    ck("keys '1', '[' and 'c'", TOOL == T_BRUSH && BRUSH_R == 5 && canvas.pixel(0, 0) == 0xffffffff);
    inject_drag(w, canvas, ox, oy, ox + 10, oy);
    ck("clipped brush reaches corner", canvas.pixel(0, 0) == 0xff5c8aff);
};

// -------------------------------------------------------------------- modes ----

def open_paint_window(title: str) -> gui.Window {
    let opt = gui.open(title, WIN_W, WIN_H);
    if (opt == none) {
        eprint("paint: no display available; using a headless window\n");
        return gui.open_headless(WIN_W, WIN_H);
    };
    opt!
};

def run_demo(path: str) -> long {
    OUT_PATH = path;
    let canvas = img.new_image(CV_W, CV_H);
    let w = open_paint_window("Y Paint - demo");
    paint_scene(canvas);
    render(w, canvas);
    let ok = canvas.save(path);
    if (ok) {
        println("paint: demo scene " + CV_W as str + "x" + CV_H as str + " saved to " + path);
    } else {
        eprint("paint: could not save " + path + "\n");
    };
    gui.close(w);
    if (ok) { 0 } else { 1 }
};

def run_verify(path: str) -> long {
    let fails = verify_png(path, true);
    if (fails == 0) { 0 } else { 1 }
};

// Under a window manager MapWindow is asynchronous. GetImage may only read
// a viewable window; wait for the first Expose before testing any presents.
def check_window(live: bool) -> gui.Window? {
    if (!live) { return some(gui.open_headless(WIN_W, WIN_H)); };
    let opened = gui.open("Y Paint - check", WIN_W, WIN_H);
    if (opened == none) { return none; };
    let w: gui.Window = opened!;
    if (gui.backend(w) != gui.X11) { return opened; };
    let waits = 0;
    let exposed = false;
    let quiet = 0;
    while (w.alive && waits < 100) {
        let next = w.poll();
        if (next == none) {
            // A window manager can maximize just after the first expose.
            // Consume its configure events before comparing server pixels.
            if (exposed && quiet >= 5) { return opened; };
            gui.wait(w, 20);
            quiet += 1;
            waits += 1;
        } else {
            quiet = 0;
            match next! {
                gui.Expose => { exposed = true; },
                gui.Close => { gui.close(w); return none; },
                _ => {}
            };
        };
    };
    gui.close(w);
    none
};

def run_check(out_path: str, live: bool) -> long {
    CHECK_FAILS = 0;
    let opened = check_window(live);
    if (opened == none) {
        eprint("FAIL: --check-live requires a visible window\n");
        return 1;
    };
    let w: gui.Window = opened!;
    let canvas = img.new_image(CV_W, CV_H);
    let backend = gui.backend_name(gui.backend(w));
    println("paint check: window backend " + backend);
    paint_scene(canvas);
    render(w, canvas);
    check_display(w, canvas);
    let ok = canvas.save(out_path);
    ck("demo PNG saved from a GUI window (" + backend + ")", ok);
    if (live) {
        // Verify a partial update without another clear or full-window present.
        canvas.fill_rect(20, 30, 5, 4, 0xf12853ff);
        w.blit_image(canvas, canvas_origin_x(w) + 20, CANVAS_Y + 30, 20, 30, 5, 4);
        gui.present(w);
        check_display(w, canvas);
    };
    gui.close(w);

    if (ok) { CHECK_FAILS += verify_png(out_path, true); };

    let tools_path = tools_path_of(out_path);
    let hw = gui.open_headless(WIN_W, WIN_H);
    let tc = new_canvas();
    selftest_tools(hw, tc, tools_path);
    gui.close(hw);

    if (CHECK_FAILS == 0) {
        println("paint check: ok");
        0
    } else {
        eprint("paint check: " + CHECK_FAILS as str + " failure(s)\n");
        1
    }
};

def usage() -> void {
    eprint("usage: paint [--out PATH] [--demo PATH | --verify PATH | --check | --check-live]\n");
    eprint("  (no mode)     interactive paint window on the desktop display\n");
    eprint("  --demo PATH   paint the complex scene in a window and save it as PNG\n");
    eprint("  --verify PATH compare decoded pixels against the original demo\n");
    eprint("  --check       verify the displayed canvas and saved demo and tool PNGs headlessly\n");
    eprint("  --check-live  also require a real display and verify full and partial updates\n");
};

def main(args: [str]) -> long {
    let mode = "interactive";
    let out = "paint.png";
    let out_given = false;
    let i = 1;
    while (i < len(args)) {
        let a = args[i];
        if (a == "--demo" && i + 1 < len(args)) {
            mode = "demo";
            out = args[i + 1];
            i += 1;
        } else if (a == "--verify" && i + 1 < len(args)) {
            mode = "verify";
            out = args[i + 1];
            i += 1;
        } else if (a == "--check" || a == "--check-live") {
            mode = a;
        } else if (a == "--out" && i + 1 < len(args)) {
            out = args[i + 1];
            out_given = true;
            i += 1;
        } else if (a == "--help" || a == "-h") {
            usage();
            return 0;
        } else {
            eprint("paint: unknown option " + a + "\n");
            usage();
            return 2;
        };
        i += 1;
    };
    OUT_PATH = out;
    if (mode == "verify") { return run_verify(out); };
    if (mode == "demo") { return run_demo(out); };
    if (mode == "--check" || mode == "--check-live") {
        if (!out_given) { out = "paint-check.png"; };
        return run_check(out, mode == "--check-live");
    };

    let canvas = new_canvas();
    let opt = gui.open("Y Paint", WIN_W, WIN_H);
    if (opt == none) {
        eprint("paint: no display available (run under a desktop or the agui display)\n");
        return 1;
    };
    let w = opt!;
    render(w, canvas);
    while (w.alive) {
        pump(w, canvas);
        if (w.alive) { gui.wait(w, 16); };
    };
    0
};

exit(main(argv()));
