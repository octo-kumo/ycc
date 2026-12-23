// It reads the renderers from inside std/ui, so su_gui.y compiles it beside a copy of
// src/y/std/ui rather than against the std pack.
// Both renderers draw the same picture: a window with everything in it, from the
// software renderer and from the GPU, compared pixel by pixel.
import std.img;
import ui;
import ui_sys as sys;
import ui_font as font;
import ui_paint as paint;
import ui_gles as gles;

let photo = img.create(64, 48);
for y in 0..48 { for x in 0..64 { photo.set_pixel(x, y, ((x > 50 ? 128 : 255) << 24) | ((x * 4) << 16) | ((y * 5) << 8) | 0x80) } }
let on = true;
let v = 40;
let s = "Ada";
def view() {
    ui.row(() => {
        ui.title("Typography AV To")
        ui.spacer()
        ui.button("Save", icon: "check").primary()
        ui.button("Open")
        ui.button("Off").disabled()
        ui.badge("New")
        ui.avatar("Ada Lovelace")
    })
    ui.grid(2, () => {
        ui.card(() => {
            on = ui.toggle("Wi-Fi", on)
            on = ui.checkbox("Updates", on)
            v = ui.slider(v, 0, 100)
            s = ui.input(s, icon: "search")
            ui.progress(0.4)
            ui.bitmap(photo, 100, 75).round(12)
        }).shadow(3)
        ui.card(() => {
            ui.plot([1.0, 4.0, 2.0, 6.0, 5.0], high: 90)
            ui.bars([3.0, 5.0, 2.0], ["a", "b", "c"], high: 80)
            ui.canvas(70, c => {
                c.ring(35.0, 35.0, 30.0, 0xff6366f1, width: 8.0, from: 0.1, turn: 0.7)
                c.ring(110.0, 35.0, 30.0, 0xff10b981, width: 8.0, turn: 0.3)
                c.line(160.0, 10.0, 260.0, 60.0, 0xffe11d48, 3.0)
            })
        }).shadow(2)
    })
    ui.row(() => { ui.text("Across") }).h(40).round_each(4, 20, 0, 12).gradient(0xff6366f1, 0xffec4899, across: true).border(0xff111111, 2)
}

let W = 760;
let H = 560;
let back = img.create(W * 5 / 4, H * 5 / 4);
let bad = 0;
// The worst difference in any channel, and where.
def compare(name: str) {
    let w = sys.width();
    let h = sys.height();
    if !gles.open(0, 0, w, h, true) { println("parity: no GPU here, skipped"); return; }
    gles.frame(ui.theme.bg);
    let to = ptr_addr(&back.px[0]);
    gles.read_pixels(to);
    let worst = 0;
    let off = 0;
    let at = 0;
    for y in 0..h {
        let a: *u32 = ptr_from(sys.pixels() + y * w * 4);
        let b: *u32 = ptr_from(to + (h - 1 - y) * w * 4);
        for x in 0..w {
            let p = *a as long;
            let q = *b as long;
            let d = max(max(abs(((p >> 16) & 255) - (q & 255)), abs(((p >> 8) & 255) - ((q >> 8) & 255))), abs((p & 255) - ((q >> 16) & 255)));
            if d > worst { worst = d; at = y * w + x; }
            if d > 4 { off++; }     // rounding of soft edges; no eye sees it
            a += 1;
            b += 1;
        }
    }
    println(f"parity: {name}, {paint.count()} quads on {gles.driver("NVIDIA") ? "NVIDIA" : "another GPU"}: worst difference {worst} of 255 at {at % w},{at / w}; {off} pixels over 4");
    if off > 0 { bad++; }
    gles.close();
}
def settle() { for i in 0..80 { if ui.frame() { view() } } }
ui.headless(W, H);
settle();
compare("light");
ui.dark(true);
settle();
compare("dark");
ui.dark(false);
ui.headless(W, H, 80);
settle();
compare("light at 125%");
exit(bad == 0 ? 0 : 1);
