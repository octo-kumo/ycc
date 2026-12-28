// paint.y -- Y Paint: a desktop paint program on std.ui, std.img and std.draw.
//
// Six tools -- brush, line, rectangle, oval, paint bucket and eraser -- draw
// with a palette of eighteen colours using std.img + std.draw for offscreen
// RGBA pixels and std.ui for the window, toolbar, swatches, status line, and
// headless verification.
//
// Modes:
//   (none)        interactive paint window
//   --demo PATH   paint the complex demo scene and save PATH
//   --verify PATH check dimensions, colour coverage and the decoded demo pixels
//   --check       verify the demo and all drawing tools headlessly via std.ui
//   --check-live  same check, also verifying the window renders via std.ui

import std.ui;
import std.img;
import std.draw;
import std.struct;
import { clamp, min, max, abs } from std.math;
import { sha256 } from std.crypto;

// SHA-256 over decoded row-major RGBA, captured from the original renderer.
const DEMO_RGBA = "0c5b2d0d2c20ef60c811f348d0ec53bca84b787c20b920c800b94b4223da9665";
const TOOLS_RGBA = "13913f64ad7c2ecfc0fcceef982d49f6e1481c550f7bdab189a19c5f49cdeb64";

const CV_W = 960;
const CV_H = 600;
const WIN_W = 1120;
const WIN_H = 760;

const T_BRUSH = 0;
const T_LINE = 1;
const T_RECT = 2;
const T_OVAL = 3;
const T_FILL = 4;
const T_ERASE = 5;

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
let VERSION: long = 0;

let CHECK_FAILS: long = 0;

def new_canvas() -> img.Image {
    let im = img.create(CV_W, CV_H);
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
    cloud_blob(im, cx, cy + 8 * k / 100, k, 0xffd6e6f5);
    cloud_blob(im, cx, cy, k, 0xffffffff);
};

def house_window(im: img.Image, x0: long, y0: long, x1: long, y1: long) -> void {
    let w = x1 - x0 + 1;
    let h = y1 - y0 + 1;
    im.fill_rect(x0, y0, w, h, 0xff9ad9f0);
    im.fill_rect(x0 + 4, y0 + 4, w - 8, 13, 0xffb9e8fa);
    im.line(x0 + 10, y1 - 8, x1 - 12, y0 + 8, 0xffe8f7ff, 3);
    im.rect(x0, y0, w, h, 0xff4a2a18, 4);
    let mx = (x0 + x1) / 2;
    let my = (y0 + y1) / 2;
    im.fill_rect(mx - 2, y0 + 2, 5, h - 4, 0xff4a2a18);
    im.fill_rect(x0 + 2, my - 2, w - 4, 5, 0xff4a2a18);
    im.fill_rect(x0 - 6, y1 + 2, w + 12, 7, 0xffd9c49c);
    im.fill_rect(x0 - 4, y1 + 10, w + 8, 13, 0xff7a4a2b);
    im.fill_ellipse(x0 + 12, y1 + 9, 12, 7, 0xff3f9a4c);
    im.fill_ellipse(mx, y1 + 8, 15, 8, 0xff4dae5a);
    im.fill_ellipse(x1 - 12, y1 + 9, 12, 7, 0xff3f9a4c);
    im.fill_circle(x0 + 10, y1 + 7, 3, 0xffff5c8a);
    im.fill_circle(mx - 4, y1 + 6, 3, 0xffffd23f);
    im.fill_circle(x1 - 10, y1 + 7, 3, 0xffff7f00);
};

def flower(im: img.Image, x: long, y: long, petal: long, sz: long, stem_to: long) -> void {
    im.line(x, y + sz, x - 2, stem_to, 0xff2f7d3b, 3);
    im.fill_ellipse(x - 8, y + sz + (stem_to - y) / 3, 7, 4, 0xff3f9a4c);
    im.fill_ellipse(x + 7, y + sz + (stem_to - y) / 2, 7, 4, 0xff3f9a4c);
    let p = sz + 3;
    im.fill_circle(x, y - p, sz, petal);
    im.fill_circle(x + p, y, sz, petal);
    im.fill_circle(x - p, y, sz, petal);
    im.fill_circle(x + (p * 3) / 4, y + (p * 3) / 4, sz, petal);
    im.fill_circle(x - (p * 3) / 4, y + (p * 3) / 4, sz, petal);
    im.fill_circle(x, y, sz - 1, 0xffffd23f);
    im.fill_circle(x, y, sz - 3, 0xffffe98a);
};

def paint_scene(im: img.Image) -> void {
    // sky
    im.gradient_v(0, 0, im.w, 390, 0xff2456a6, 0xffbfe6fb);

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
        im.line(x0, y0, x1, y1, 0xffffcf4a, 6);
        ri += 1;
    };
    im.fill_circle(sx, sy, 86, 0xffffe7a3);
    im.fill_circle(sx, sy, 68, 0xffffd35c);
    im.fill_circle(sx, sy, 52, 0xffffbe2f);
    im.fill_circle(sx, sy, 38, 0xfffff3b5);

    // clouds
    cloud(im, 150, 95, 100);
    cloud(im, 390, 72, 75);
    cloud(im, 625, 150, 65);

    // birds
    im.line(240, 138, 250, 146, 0xff1b2a41, 3);
    im.line(250, 146, 260, 138, 0xff1b2a41, 3);
    im.line(274, 118, 282, 124, 0xff1b2a41, 3);
    im.line(282, 124, 290, 118, 0xff1b2a41, 3);
    im.line(672, 72, 681, 79, 0xff1b2a41, 3);
    im.line(681, 79, 690, 72, 0xff1b2a41, 3);

    // distant hills
    im.fill_ellipse(140, 392, 300, 72, 0xff6aa87a);
    im.fill_ellipse(480, 392, 340, 58, 0xff5b9b6a);
    im.fill_ellipse(880, 392, 260, 86, 0xff66a473);

    // ground
    im.fill_rect(0, 390, im.w, im.h - 390, 0xff4ea457);
    im.fill_ellipse(120, 620, 420, 170, 0xff479b50);
    im.fill_ellipse(820, 620, 460, 150, 0xff429448);

    // grass blades
    let gi = 0;
    while (gi < 520) {
        let gx = (gi * 197 + 37) % 960;
        let gy = 396 + ((gi * 71 + 13) % 198);
        let gh = 3 + ((gi * 13) % 7);
        let lean = ((gi * 7) % 5) - 2;
        let gc = 0xff63bd66;
        if ((gi % 3) == 0) { gc = 0xff2f7d3b; } else if ((gi % 3) == 2) { gc = 0xff74c977; };
        im.line(gx, gy, gx + lean, gy - gh, gc, 2);
        gi += 1;
    };

    // picket fence
    let fx = 40;
    while (fx <= 292) {
        im.fill_rect(fx, 352, 11, 67, 0xfff2ead8);
        im.fill_rect(fx + 7, 352, 4, 67, 0xffd6cab0);
        fx += 42;
    };
    im.fill_rect(40, 368, 263, 8, 0xffece2cc);
    im.fill_rect(40, 398, 263, 8, 0xffece2cc);

    // garden path
    im.fill_trapezoid(437, 46, 395, 170, 390, im.h - 1, 0xffd8b88a);
    im.fill_ellipse(455, 428, 18, 8, 0xffe9d3ad);
    im.fill_ellipse(462, 470, 20, 9, 0xffe9d3ad);
    im.fill_ellipse(470, 518, 23, 10, 0xffe9d3ad);
    im.fill_ellipse(478, 568, 26, 11, 0xffe9d3ad);

    // house
    im.fill_rect(548, 196, 33, 55, 0xff8a4b3c);
    im.fill_rect(548, 210, 33, 4, 0xff743a2e);
    im.fill_rect(548, 224, 33, 4, 0xff743a2e);
    im.fill_rect(548, 238, 33, 4, 0xff743a2e);
    im.fill_rect(544, 192, 41, 9, 0xff6d3429);

    im.fill_rect(330, 280, 281, 111, 0xfff0dcb8);
    im.fill_rect(588, 280, 23, 111, 0xffdcc59c);
    im.fill_rect(332, 302, 277, 3, 0xffdcc59c);
    im.fill_rect(332, 324, 277, 3, 0xffdcc59c);
    im.fill_rect(332, 346, 277, 3, 0xffdcc59c);
    im.fill_rect(332, 368, 277, 3, 0xffdcc59c);
    im.fill_rect(326, 378, 289, 13, 0xff9c9082);
    im.fill_rect(326, 378, 289, 3, 0xff857a6e);

    // roof
    im.fill_triangle(292, 284, 470, 188, 648, 284, 0xffa63b2e);
    im.fill_triangle(470, 188, 648, 284, 470, 284, 0xff8c2f25);
    im.fill_rect(288, 280, 365, 9, 0xff74271f);
    im.line(292, 284, 470, 188, 0xff5c1e18, 5);
    im.line(470, 188, 648, 284, 0xff5c1e18, 5);

    // chimney smoke
    im.fill_ellipse(556, 168, 16, 12, 0xffe3e3e3);
    im.fill_ellipse(544, 146, 20, 15, 0xffd6d6d6);
    im.fill_ellipse(528, 122, 25, 18, 0xffc8c8c8);
    im.fill_ellipse(508, 98, 30, 21, 0xffbdbdbd);

    // door
    im.fill_rect(436, 316, 51, 75, 0xff6a3f26);
    im.rect(432, 312, 59, 79, 0xff4a2a18, 3);
    im.rect(444, 326, 35, 27, 0xff7d4d30, 2);
    im.rect(444, 358, 35, 25, 0xff7d4d30, 2);
    im.fill_circle(479, 354, 4, 0xffffcc33);
    im.fill_rect(428, 388, 67, 7, 0xff8c8275);

    // windows
    house_window(im, 350, 306, 412, 356);
    house_window(im, 518, 306, 580, 356);

    // bushes
    im.fill_ellipse(318, 376, 36, 24, 0xff3e8e46);
    im.fill_ellipse(300, 382, 30, 20, 0xff357e3c);
    im.fill_ellipse(310, 368, 16, 10, 0xff5fbd63);
    im.fill_ellipse(622, 376, 36, 24, 0xff3e8e46);
    im.fill_ellipse(640, 382, 30, 20, 0xff357e3c);
    im.fill_ellipse(630, 368, 16, 10, 0xff5fbd63);

    // tree
    im.fill_rect(760, 300, 41, 93, 0xff6b4423);
    im.fill_rect(786, 300, 15, 93, 0xff55351b);
    im.fill_ellipse(780, 390, 42, 12, 0xff5a3a1e);
    im.line(780, 332, 740, 295, 0xff5a3a1e, 9);
    im.line(780, 342, 825, 300, 0xff5a3a1e, 8);
    im.fill_ellipse(780, 265, 105, 78, 0xff2e7d3f);
    im.fill_ellipse(720, 270, 60, 52, 0xff2e7d3f);
    im.fill_ellipse(845, 268, 62, 55, 0xff2e7d3f);
    im.fill_ellipse(750, 240, 66, 52, 0xff3d9a4c);
    im.fill_ellipse(815, 235, 70, 55, 0xff3d9a4c);
    im.fill_ellipse(782, 215, 62, 46, 0xff4dae5a);
    im.fill_ellipse(752, 230, 30, 22, 0xff6ec96f);
    im.fill_ellipse(810, 222, 34, 24, 0xff79d177);
    let li = 0;
    while (li < 140) {
        let lx = 670 + ((li * 53 + 11) % 220);
        let ly = 185 + ((li * 29 + 7) % 140);
        if (draw.in_ellipse(780, 255, 100, 74, lx, ly)) {
            let lc = 0xff3f9a4c;
            if ((li % 4) == 0) { lc = 0xff256b32; }
            else if ((li % 4) == 1) { lc = 0xff59b85c; }
            else if ((li % 4) == 2) { lc = 0xff85d982; };
            im.fill_circle(lx, ly, 2 + (li % 3), lc);
        };
        li += 1;
    };

    // flowers
    flower(im, 70, 500, 0xffff4d6d, 7, 585);
    flower(im, 140, 545, 0xffffd23f, 8, 595);
    flower(im, 205, 485, 0xffffffff, 6, 570);
    flower(im, 270, 560, 0xffb266ff, 8, 598);
    flower(im, 320, 520, 0xffff8c42, 7, 590);
    flower(im, 635, 505, 0xffff6699, 7, 588);
    flower(im, 690, 555, 0xffffd23f, 8, 598);
    flower(im, 855, 500, 0xffff4d6d, 7, 585);
    flower(im, 915, 548, 0xffffffff, 8, 598);
    flower(im, 880, 455, 0xffb266ff, 6, 540);
    flower(im, 112, 455, 0xffff8c42, 6, 540);
    flower(im, 650, 462, 0xffffffff, 6, 548);
    flower(im, 340, 570, 0xffff4d6d, 7, 598);
    flower(im, 820, 575, 0xffffd23f, 7, 598);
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
            let c = im.pixel(x, y) & 0xffffff;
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
            let c = im.pixel(x, y) & 0xffffff;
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
    if let { error: _ } = loaded {
        eprint("FAIL: cannot load PNG " + path + "\n");
        return 1;
    };
    let im = (loaded as { value: img.Image }).value;
    let fails = verify_scene(im, verbose);
    if (fails == 0) {
        fails += expect("decoded demo matches original RGBA pixels", struct.hex(sha256(im.px)) == DEMO_RGBA);
    };
    if (fails == 0) {
        println("paint verify: " + path + " ok");
    } else {
        eprint("paint verify: " + path + " FAILED (" + fails as str + ")\n");
    };
    fails
};

// ------------------------------------------------------------- edit actions ----

def save_with_message(canvas: img.Image) -> void {
    if (canvas.save(OUT_PATH) is Ok<void>) {
        MSG = "saved PNG: " + OUT_PATH;
        ui.set_title("Y Paint - " + OUT_PATH);
    } else {
        MSG = "save FAILED: " + OUT_PATH;
    };
};

def update_stroke(canvas: img.Image, cx: long, cy: long) -> void {
    let px = clamp(cx, 0, CV_W - 1);
    let py = clamp(cy, 0, CV_H - 1);
    let ink = 0xff000000 | COLOR;
    if (DRAG_TOOL == T_BRUSH || DRAG_TOOL == T_ERASE) {
        let r = BRUSH_R;
        if (DRAG_TOOL == T_ERASE) { r += 5; ink = 0xffffffff; };
        canvas.line(LAST_CX, LAST_CY, px, py, ink, width: 2 * r + 1);
    } else {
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
        PREVIEW = true;
    };
    LAST_CX = px;
    LAST_CY = py;
    VERSION += 1;
};

def begin_stroke(canvas: img.Image, cx: long, cy: long) -> void {
    DRAG_TOOL = TOOL;
    DRAGGING = TOOL != T_FILL;
    START_CX = cx;
    START_CY = cy;
    LAST_CX = cx;
    LAST_CY = cy;
    if (TOOL == T_FILL) {
        let b: draw.Bounds = { x: 0, y: 0, w: 0, h: 0 };
        let n = canvas.flood_fill(cx, cy, 0xff000000 | COLOR, b);
        MSG = "filled " + n as str + " pixels with #" + f"{COLOR:06x}";
        VERSION += 1;
    } else if (TOOL == T_BRUSH || TOOL == T_ERASE) {
        update_stroke(canvas, cx, cy);
        MSG = if (TOOL == T_BRUSH) { "painting with the brush" } else { "erasing" };
    } else {
        if (SNAP == none) { SNAP = some(img.create(CV_W, CV_H)); };
        PREVIEW = false;
        MSG = "dragging " + TOOL_NAMES[TOOL] + "...";
    };
};

def finish_stroke(canvas: img.Image, cx: long, cy: long) -> void {
    if (!DRAGGING) { return; };
    if (DRAG_TOOL == T_BRUSH) {
        MSG = "brush stroke done";
    } else if (DRAG_TOOL == T_ERASE) {
        MSG = "erased";
    } else {
        if (!PREVIEW || LAST_CX != cx || LAST_CY != cy) { update_stroke(canvas, cx, cy); };
        MSG = TOOL_NAMES[DRAG_TOOL] + " drawn";
    };
    DRAGGING = false;
};

def replace_canvas(canvas: img.Image, demo: bool) -> void {
    DRAGGING = false;
    if (demo) {
        paint_scene(canvas);
        MSG = "painted the demo scene: sky, sun, clouds, hills, grass, fence, path, house, tree, flowers";
    } else {
        canvas.fill(0xffffffff);
        MSG = "cleared canvas";
    };
    VERSION += 1;
};

def draw_ui(canvas: img.Image) -> void {
    if ui.key("ctrl+s") { save_with_message(canvas); }
    else if ui.key("b") || ui.key("1") { TOOL = T_BRUSH; MSG = "tool: Brush"; }
    else if ui.key("l") || ui.key("2") { TOOL = T_LINE; MSG = "tool: Line"; }
    else if ui.key("r") || ui.key("3") { TOOL = T_RECT; MSG = "tool: Rect"; }
    else if ui.key("o") || ui.key("4") { TOOL = T_OVAL; MSG = "tool: Oval"; }
    else if ui.key("f") || ui.key("5") { TOOL = T_FILL; MSG = "tool: Fill"; }
    else if ui.key("x") || ui.key("6") { TOOL = T_ERASE; MSG = "tool: Erase"; }
    else if ui.key("d") { replace_canvas(canvas, true); }
    else if ui.key("c") { replace_canvas(canvas, false); }
    else if ui.key("s") { save_with_message(canvas); }
    else if ui.key("q") { ui.quit(); }
    else if ui.key("[") || ui.key("-") { BRUSH_R = clamp(BRUSH_R - 1, 2, 24); MSG = "brush radius " + BRUSH_R as str; }
    else if ui.key("]") || ui.key("=") { BRUSH_R = clamp(BRUSH_R + 1, 2, 24); MSG = "brush radius " + BRUSH_R as str; }

    ui.column(() => {
        ui.row(() => {
            for i in 0..6 {
                let b = ui.button(TOOL_NAMES[i]).small();
                if i == TOOL { b.primary(); }
                if b.clicked() { TOOL = i; MSG = "tool: " + TOOL_NAMES[i]; }
            }
            ui.spacer();
            if ui.button("Demo").small().clicked() { replace_canvas(canvas, true); }
            if ui.button("Save").small().clicked() { save_with_message(canvas); }
            if ui.button("Clear").small().clicked() { replace_canvas(canvas, false); }
        }).gap(6).wide();

        ui.row(() => {
            for i in 0..18 {
                let sw = ui.space(22).h(22).round(4).bg(0xff000000 | PALETTE[i]);
                if i == COLOR_IDX { sw.border(0xffffffff, 2); }
                if sw.clicked() { COLOR_IDX = i; COLOR = PALETTE[i]; }
            }
            ui.spacer();
            ui.caption(f"#{COLOR:06x}  {TOOL_NAMES[TOOL]}  r={BRUSH_R}");
        }).gap(4).wide();

        let ox = (ui.width() - CV_W) / 2;
        if ox < 0 { ox = 0; }
        let oy = 84;
        let view = ui.bitmap(canvas, CV_W, CV_H, version: VERSION).border(0xff0e1116, 2);
        let cx = ui.pointer_x() - ox;
        let cy = ui.pointer_y() - oy;
        MOUSE_X = cx;
        MOUSE_Y = cy;
        if view.pressed() {
            if !DRAGGING && cx >= 0 && cx < CV_W && cy >= 0 && cy < CV_H {
                begin_stroke(canvas, cx, cy);
            } else if DRAGGING {
                update_stroke(canvas, cx, cy);
            }
        } else if DRAGGING {
            finish_stroke(canvas, cx, cy);
        }

        ui.caption(MSG);
        ui.caption("keys: b brush  l line  r rect  o oval  f fill  x erase  d demo  c clear  s save  [ ] brush  q quit").muted();
    }).gap(6).pad(12, 10).wide();
};

// ------------------------------------------------------------- self-testing ----

def ck(name: str, ok: bool) -> void {
    if (!ok) {
        CHECK_FAILS += 1;
        eprint("FAIL: " + name + "\n");
    };
};

def selftest_tools(canvas: img.Image, save_path: str) -> void {
    OUT_PATH = save_path;

    // 1. red brush stroke
    COLOR_IDX = 5; COLOR = PALETTE[5]; TOOL = T_BRUSH;
    begin_stroke(canvas, 80, 100);
    update_stroke(canvas, 180, 100);
    update_stroke(canvas, 280, 100);
    finish_stroke(canvas, 280, 100);
    ck("brush stroke is red", canvas.pixel(180, 100) == 0xffff0000);
    ck("brush start is red", canvas.pixel(80, 100) == 0xffff0000);

    // 2. blue line
    COLOR_IDX = 13; COLOR = PALETTE[13]; TOOL = T_LINE;
    begin_stroke(canvas, 100, 180);
    update_stroke(canvas, 70, 140);
    update_stroke(canvas, 300, 180);
    finish_stroke(canvas, 300, 180);
    ck("line tool is blue", canvas.pixel(200, 180) == 0xff0066ff);

    // 3. green rectangle outline
    COLOR_IDX = 10; COLOR = PALETTE[10]; TOOL = T_RECT;
    begin_stroke(canvas, 400, 100);
    update_stroke(canvas, 370, 60);
    update_stroke(canvas, 560, 220);
    finish_stroke(canvas, 560, 220);
    ck("rect corner is green", canvas.pixel(400, 100) == 0xff009a3c);
    ck("rect edge is green", canvas.pixel(559, 160) == 0xff009a3c);
    ck("rect interior is white", canvas.pixel(480, 160) == 0xffffffff);

    // 4. orange oval outline
    COLOR_IDX = 6; COLOR = PALETTE[6]; TOOL = T_OVAL;
    begin_stroke(canvas, 620, 100);
    update_stroke(canvas, 590, 60);
    update_stroke(canvas, 800, 220);
    finish_stroke(canvas, 800, 220);
    ck("oval top is orange", canvas.pixel(710, 100) == 0xffff7f00);
    ck("oval interior is white", canvas.pixel(710, 160) == 0xffffffff);

    // 5. purple paint bucket inside the rectangle
    COLOR_IDX = 15; COLOR = PALETTE[15]; TOOL = T_FILL;
    begin_stroke(canvas, 480, 160);
    ck("bucket fills rect interior purple", canvas.pixel(500, 180) == 0xff8a2be2);
    ck("bucket does not leak outside rect", canvas.pixel(360, 300) == 0xffffffff);

    // 6. eraser over the fill
    TOOL = T_ERASE;
    begin_stroke(canvas, 450, 150);
    update_stroke(canvas, 520, 150);
    finish_stroke(canvas, 520, 150);
    ck("eraser restores white", canvas.pixel(485, 150) == 0xffffffff);

    // 7. Save button writes a PNG readable with std/img
    save_with_message(canvas);
    ck("Save reports success", MSG == "saved PNG: " + save_path);
    let loaded = img.load(save_path);
    if let { value: im } = loaded {
        ck("Save writes a loadable PNG", im.w == CV_W && im.h == CV_H);
        ck("decoded tools match original RGBA pixels", struct.hex(sha256(im.px)) == TOOLS_RGBA);
    } else {
        ck("Save writes a loadable PNG", false);
    };

    // 8. Clear
    replace_canvas(canvas, false);
    ck("Clear empties the canvas", canvas.pixel(10, 10) == 0xffffffff && canvas.pixel(500, 180) == 0xffffffff);

    // 9. Demo
    replace_canvas(canvas, true);
    CHECK_FAILS += verify_scene(canvas, false);

    // 10. Edge-clipped stroke
    COLOR_IDX = 17; COLOR = PALETTE[17]; TOOL = T_BRUSH;
    replace_canvas(canvas, false);
    begin_stroke(canvas, 0, 0);
    update_stroke(canvas, 10, 0);
    finish_stroke(canvas, 10, 0);
    ck("clipped brush reaches corner", canvas.pixel(0, 0) == 0xffff5c8a);
};

def tools_path_of(path: str) -> str {
    if (path.lower().ends_with(".png") && len(path) > 4) {
        path[0:len(path) - 4] + "-tools.png"
    } else {
        path + "-tools.png"
    }
};

// -------------------------------------------------------------------- modes ----

def run_demo(path: str) -> long {
    OUT_PATH = path;
    let canvas = img.create(CV_W, CV_H);
    paint_scene(canvas);
    let ok = canvas.save(path) is Ok<void>;
    if (ok) {
        println("paint: demo scene " + CV_W as str + "x" + CV_H as str + " saved to " + path);
    } else {
        eprint("paint: could not save " + path + "\n");
    };
    if (ok) { 0 } else { 1 }
};

def run_verify(path: str) -> long {
    let fails = verify_png(path, true);
    if (fails == 0) { 0 } else { 1 }
};

def run_check(out_path: str) -> long {
    CHECK_FAILS = 0;
    let canvas = img.create(CV_W, CV_H);
    ui.headless(WIN_W, WIN_H);
    paint_scene(canvas);
    if ui.frame() { draw_ui(canvas); }
    if ui.frame() { draw_ui(canvas); }
    println("paint check: window backend " + ui.backend());
    let ok = canvas.save(out_path) is Ok<void>;
    ck("demo PNG saved from a std.ui window", ok);
    if (ok) { CHECK_FAILS += verify_png(out_path, true); };

    let tools_path = tools_path_of(out_path);
    let tc = new_canvas();
    selftest_tools(tc, tools_path);
    ui.quit();
    ui.frame();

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
    eprint("  --demo PATH   paint the complex scene and save it as PNG\n");
    eprint("  --verify PATH compare decoded pixels against the original demo\n");
    eprint("  --check       verify the demo, tool PNGs and std.ui layout headlessly\n");
    eprint("  --check-live  same check, printing the std.ui backend\n");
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
        return run_check(out);
    };

    let canvas = new_canvas();
    ui.window("Y Paint", WIN_W, WIN_H, pad: 0);
    while ui.frame() { draw_ui(canvas); }
    0
};

exit(main(argv()));
