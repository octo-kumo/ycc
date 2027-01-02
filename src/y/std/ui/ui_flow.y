// std/ui/ui_flow.y -- layout: from the box tree to rectangles.
//
// Four sweeps over the flat box array and no recursion. Widths are measured from the
// leaves up and handed out from the window down; then, with every width known, text
// wraps, heights are measured up and handed out down together with positions.
// Everything is whole device pixels (in 26.6), so edges are always sharp.
import { Box, box, count, slot, FIT, FIXED, PERCENT, GROW, COLUMN, ROW, GRID, STACK, START, CENTER, END, STRETCH, BETWEEN, SCROLL_X, SCROLL_Y, FLOAT, LAYER, WRAP, ELLIPSIS, NO_WRAP, TYPING, SIZED, text_at } from "./ui_box.y";
import ui_mem as mem;
import ui_text as text;

export { run, stale, BELOW, ABOVE, MIDDLE, POINT, FILL, CORNER, SIDE, limit_scroll };

// where a layer goes
const BELOW = 0;            // under its anchor, or above when there is no room
const ABOVE = 1;            // centred above its anchor (a tip), or below
const MIDDLE = 2;           // the middle of the window
const POINT = 3;            // at ax, ay
const FILL = 4;             // all of the window
const CORNER = 5;           // bottom right of the window
const SIDE = 6;             // to the right of its anchor, or to the left

let win_w = 0;
let win_h = 0;
let edge = 0;
let resized = false;
/** True when a box that was described from its size turned out another size. */
def stale() -> bool { resized }

def whole(v: long) -> long { (v + 63) >> 6 << 6 }
def clamp(v: long, lo: long, hi: long) -> long { v > hi ? max(hi, lo) : v < lo ? lo : v }

/** Lay out the frame's boxes in a window of w x h; layers stay `margin` away from
its edges. */
def run(w: long, h: long, margin: long, snap_scroll: bool) -> void {
    win_w = w;
    win_h = h;
    edge = margin;
    resized = false;
    let n = count();
    let i = n - 1;
    while i >= 0 { widths_up(box(i)); i--; }
    for k in 0..n { widths_down(k) }
    i = n - 1;
    while i >= 0 { heights_up(box(i)); i--; }
    for k in 0..n { place(k, snap_scroll) }
}

// ------------------------------------------------------------------ widths ----

def widths_up(b: Box) -> void {
    let pad = b.pl as long + b.pr as long;
    let natural = 0;
    let least = 0;
    if b.len > 0 {
        let p = text_at(b.text as long);
        let advance = text.measure(p, b.len as long, b.face as long, b.size as long);
        b.advance = (text.single_line() ? advance : -1) as i32;
        natural = whole(advance);
        if b.flags & (TYPING | ELLIPSIS) == 0 {
            least = b.flags & NO_WRAP != 0 ? natural : min(natural, whole(text.widest_word()));
        }
    }
    let k = 0;
    let c = b.first as long;
    let widest = 0;
    let widest_least = 0;
    while c >= 0 {
        let q = box(c);
        if q.flags & FLOAT == 0 {
            k++;
            widest = max(widest, q.fw as long);
            widest_least = max(widest_least, q.lw as long);
            if b.dir == ROW { natural += q.fw; least += q.lw; }
        }
        c = q.next as long;
    }
    let gaps = k > 1 ? (k - 1) * b.gap as long : 0;
    if b.dir == ROW && k > 0 {
        natural += gaps;
        least = b.flags & WRAP != 0 ? widest_least : least + gaps;
    } else if b.dir == GRID && k > 0 {
        let cols = b.cols > 0 ? min(b.cols as long, k) : k;
        natural = widest * cols + (cols - 1) * b.gap as long;
        least = b.cols > 0 ? widest_least * cols + (cols - 1) * b.gap as long : widest_least;
        if b.cols == 0 { natural = max(natural, b.iw as long); }
    } else {
        natural = max(natural, widest);
        least = max(least, widest_least);
    }
    if b.flags & SCROLL_X != 0 { least = 0; }
    b.cw = (natural + pad) as i32;
    natural += pad;
    least += pad;
    if b.mw == FIXED { natural = b.sw as long; least = natural; }
    b.fw = clamp(natural, b.minw as long, b.maxw as long) as i32;
    b.lw = clamp(least, b.minw as long, b.maxw as long) as i32;
    if b.lw > b.fw { b.lw = b.fw; }
}

// Share `room` among the children of a row or column. The size each wants is in .w
// (or .h), the least it takes in .lw (or .kh); GROW children take what is left.
def share(b: Box, room: long, across: bool) -> void {
    let rigid = 0;                      // what non-growing children want
    let slack = 0;                      // and how much of it they could give up
    let weights = 0;
    let floor = 0;
    let k = 0;
    let c = b.first as long;
    while c >= 0 {
        let q = box(c);
        if q.flags & FLOAT == 0 {
            k++;
            let mode = across ? q.mw as long : q.mh as long;
            let want = across ? q.w as long : q.h as long;
            let low = across ? q.lw as long : q.kh as long;
            if mode == GROW { weights += across ? q.sw as long : q.sh as long; floor += low; }
            else { rigid += want; slack += max(want - low, 0); }
        }
        c = q.next as long;
    }
    let space = room - (k > 1 ? (k - 1) * b.gap as long : 0);
    let excess = rigid + floor - space;
    let cut = 0;
    if excess > 0 && slack > 0 {
        cut = min(excess, slack);
        c = b.first as long;
        let done = 0;                   // cumulative, so rounding does not add up
        while c >= 0 {
            let q = box(c);
            let mode = across ? q.mw as long : q.mh as long;
            if q.flags & FLOAT == 0 && mode != GROW {
                let want = across ? q.w as long : q.h as long;
                let low = across ? q.lw as long : q.kh as long;
                let before = whole(cut * done / slack);
                done += max(want - low, 0);
                let less = whole(cut * done / slack) - before;
                if across { q.w = max(want - less, 0) as i32; } else { q.h = max(want - less, 0) as i32; }
            }
            c = q.next as long;
        }
    }
    if weights == 0 { return; }
    // children whose share is less than they need get what they need; repeat for the rest
    let left = max(space - (rigid - cut), 0);
    let settled = false;
    let w = weights;
    while !settled {
        settled = true;
        c = b.first as long;
        while c >= 0 {
            let q = box(c);
            let mode = across ? q.mw as long : q.mh as long;
            if q.flags & FLOAT == 0 && mode == GROW {
                let part = across ? q.sw as long : q.sh as long;
                let low = across ? q.lw as long : q.kh as long;
                let high = across ? q.maxw as long : q.maxh as long;
                let have = across ? q.w as long : q.h as long;
                if have < 0 && w > 0 {
                    let mine = left * part / w;
                    let fixed = mine < low ? low : mine > high ? high : -1;
                    if fixed >= 0 {
                        if across { q.w = fixed as i32; } else { q.h = fixed as i32; }
                        left = max(left - fixed, 0);
                        w -= part;
                        settled = false;
                    }
                }
            }
            c = q.next as long;
        }
    }
    c = b.first as long;
    let run = 0;
    while c >= 0 {
        let q = box(c);
        let mode = across ? q.mw as long : q.mh as long;
        let have = across ? q.w as long : q.h as long;
        if q.flags & FLOAT == 0 && mode == GROW && have < 0 {
            let part = across ? q.sw as long : q.sh as long;
            let from = (left * run / max(w, 1)) >> 6 << 6;
            run += part;
            let to = (left * run / max(w, 1)) >> 6 << 6;
            if across { q.w = (to - from) as i32; } else { q.h = (to - from) as i32; }
        }
        c = q.next as long;
    }
}

def grid_cols(b: Box, room: long) -> long {
    if b.cols > 0 { return b.cols as long }
    let gap = b.gap as long;
    max((room + gap) / max(b.iw as long + gap, 64), 1)
}

def widths_down(i: long) -> void {
    let b = box(i);
    if i == 0 { b.w = win_w as i32; }
    else if b.flags & LAYER != 0 {
        let w = min(b.fw as long, win_w - edge * 2);
        if b.place == FILL { w = win_w; }
        else if b.place == BELOW && b.anchor >= 0 && b.ax > 0 { w = max(w, box(b.anchor as long).w as long); }
        b.w = w as i32;
    }
    let room = max(b.w as long - b.pl as long - b.pr as long, 0);
    if b.first < 0 { return; }
    let free = b.flags & SCROLL_X != 0;
    let c = b.first as long;
    if b.dir == ROW && b.flags & WRAP == 0 {
        while c >= 0 {
            let q = box(c);
            q.w = (q.mw == GROW && q.flags & FLOAT == 0 ? -1 : q.mw == PERCENT ? percent(q, room) : q.fw as long) as i32;
            c = q.next as long;
        }
        share(b, free ? max(room, b.cw as long - b.pl as long - b.pr as long) : room, true);
        return;
    }
    let cols = b.dir == GRID ? grid_cols(b, room) : 1;
    let gap = b.gap as long;
    let k = 0;
    while c >= 0 {
        let q = box(c);
        if q.flags & FLOAT != 0 { q.w = (q.mw == PERCENT ? percent(q, room) : q.mw == GROW ? room : q.fw as long) as i32; }
        else if b.dir == GRID {
            let at = k % cols;
            q.w = (((room + gap) * (at + 1) / cols >> 6 << 6) - ((room + gap) * at / cols >> 6 << 6) - gap) as i32;
            k++;
        } else {
            let align = q.own == 255 ? b.cross as long : q.own as long;
            if b.dir != COLUMN { align = q.own == 255 ? b.main as long : q.own as long; }
            let w = q.fw as long;
            if q.mw == PERCENT { w = percent(q, room); }
            else if q.mw == GROW || (q.mw == FIT && align == STRETCH && b.dir != ROW) { w = clamp(room, q.lw as long, q.maxw as long); }
            else if q.mw == FIT { w = clamp(min(w, room), min(q.lw as long, w), q.maxw as long); }
            q.w = w as i32;
        }
        c = q.next as long;
    }
}

def percent(q: Box, room: long) -> long { clamp((room * q.sw as long / 100) >> 6 << 6, q.minw as long, q.maxw as long) }

// ----------------------------------------------------------------- heights ----

def heights_up(b: Box) -> void {
    let pad = b.pt as long + b.pb as long;
    let natural = 0;
    let least = 0;
    if b.len > 0 {
        let lh = b.lh as long;
        let room = b.w as long - b.pl as long - b.pr as long;
        if b.flags & (NO_WRAP | ELLIPSIS) != 0 || (b.advance >= 0 && b.advance <= room + 32) { natural = lh; }
        else {
            let at = text_at(b.text as long);
            let end = at + b.len as long;
            let more = true;
            while more {
                let from = at;
                at = text.wrap(at, end, b.face as long, b.size as long, room + 32);
                natural += lh;
                more = at < end && at > from;
            }
            // a field shows the empty line after a final newline
            if b.flags & TYPING != 0 && mem.load8(end - 1) == 10 { natural += lh; }
        }
        least = natural;
    }
    let need = natural;
    let c = b.first as long;
    if c >= 0 {
        let k = 0;
        let gap = b.gap as long;
        let tall = 0;
        let tall_least = 0;
        let sum = 0;
        let sum_least = 0;
        let sum_need = 0;               // when what can grow is as small as it gets
        let line = 0;
        let room = b.w as long - b.pl as long - b.pr as long;
        let cols = b.dir == GRID ? grid_cols(b, room) : 1;
        while c >= 0 {
            let q = box(c);
            if q.flags & FLOAT == 0 {
                if b.dir == COLUMN {
                    sum += q.fh as long + (k > 0 ? gap : 0);
                    sum_least += q.kh as long + (k > 0 ? gap : 0);
                    sum_need += (q.mh == GROW ? q.kh as long : q.fh as long) + (k > 0 ? gap : 0);
                } else if b.dir == GRID {
                    if k % cols == 0 { sum += tall + (k > 0 ? gap : 0); tall = 0; }
                    tall = max(tall, q.fh as long);
                } else if b.dir == ROW && b.flags & WRAP != 0 {
                    if line > 0 && line + gap + q.w as long > room { sum += tall + gap; tall = 0; line = 0; }
                    line += q.w as long + (line > 0 ? gap : 0);
                    tall = max(tall, q.fh as long);
                } else {
                    tall = max(tall, q.fh as long);
                    tall_least = max(tall_least, q.kh as long);
                }
                k++;
            }
            c = q.next as long;
        }
        let inside = sum + tall;
        natural = max(natural, inside);
        need = max(need, b.dir == COLUMN ? sum_need : inside);
        least = max(least, b.dir == COLUMN ? sum_least : b.dir == GRID || b.flags & WRAP != 0 ? inside : tall_least);
    }
    b.ch = (need + pad) as i32;
    if b.flags & SCROLL_Y != 0 { least = 0; }
    natural += pad;
    least += pad;
    if b.mh == FIXED { natural = b.sh as long; least = natural; }
    b.fh = clamp(natural, b.minh as long, b.maxh as long) as i32;
    b.kh = min(clamp(least, b.minh as long, b.maxh as long), b.fh as long) as i32;
}

def middle(room: long, size: long) -> long { max((room - size) / 2, 0) >> 6 << 6 }

/** Keep a scroll offset inside its content. */
def limit_scroll(v: long, content: long, view: long) -> long { clamp(v, 0, max(content - view, 0)) }

def place(i: long, snap_scroll: bool) -> void {
    let b = box(i);
    if i == 0 { b.x = 0 as i32; b.y = 0 as i32; b.h = win_h as i32; }
    else if b.flags & LAYER != 0 { place_layer(b); }
    let gap = b.gap as long;
    let room = max(b.h as long - b.pt as long - b.pb as long, 0);
    let wide = max(b.w as long - b.pl as long - b.pr as long, 0);
    let x = b.x as long + b.pl as long;
    let y = b.y as long + b.pt as long;
    let s = slot(b.slot as long);
    if b.flags & (SCROLL_X | SCROLL_Y) != 0 {
        s.cw = b.cw;
        s.ch = b.ch;
        if b.flags & SCROLL_X != 0 {
            s.tx = limit_scroll(s.tx as long, b.cw as long, b.w as long) as i32;
            s.sx = snap_scroll ? s.tx : limit_scroll(s.sx as long, b.cw as long, b.w as long) as i32;
            x -= s.sx as long >> 6 << 6;
        }
        if b.flags & SCROLL_Y != 0 {
            s.ty = limit_scroll(s.ty as long, b.ch as long, b.h as long) as i32;
            s.sy = snap_scroll ? s.ty : limit_scroll(s.sy as long, b.ch as long, b.h as long) as i32;
            y -= s.sy as long >> 6 << 6;
            room = max(room, b.ch as long - b.pt as long - b.pb as long);
        }
    }
    if b.flags & SIZED != 0 && (s.w != b.w || s.h != b.h) { resized = true; }
    s.x = b.x;
    s.y = b.y;
    s.w = b.w;
    s.h = b.h;
    if b.first < 0 { return; }

    let c = b.first as long;
    if b.dir == COLUMN {
        while c >= 0 {
            let q = box(c);
            q.h = (q.mh == GROW && q.flags & FLOAT == 0 ? -1 : q.mh == PERCENT ? clamp((room * q.sh as long / 100) >> 6 << 6, q.minh as long, q.maxh as long) : q.fh as long) as i32;
            c = q.next as long;
        }
        share(b, room, false);
    }
    // what is left over along the axis
    let used = 0;
    let k = 0;
    c = b.first as long;
    while c >= 0 {
        let q = box(c);
        if q.flags & FLOAT == 0 { used += b.dir == COLUMN ? q.h as long : q.w as long; k++; }
        c = q.next as long;
    }
    used += k > 1 ? (k - 1) * gap : 0;
    let extra = max((b.dir == COLUMN ? room : wide) - used, 0);
    let lead = b.main == CENTER ? extra / 2 >> 6 << 6 : b.main == END ? extra : 0;
    let along = 0;
    let wraps = b.dir == ROW && b.flags & WRAP != 0;
    if b.dir == GRID || wraps { lead = 0; }
    let cols = b.dir == GRID ? grid_cols(b, wide) : 1;
    let line_y = 0;
    let line_h = 0;
    let line_w = 0;
    let at = 0;
    c = b.first as long;
    while c >= 0 {
        let q = box(c);
        let align = q.own == 255 ? b.cross as long : q.own as long;
        if q.flags & FLOAT != 0 {
            q.h = (q.mh == PERCENT ? (room * q.sh as long / 100) >> 6 << 6 : q.mh == GROW ? room : q.fh as long) as i32;
            // negative offsets count from the far edge
            q.x = (q.ax >= 0 ? b.x + q.ax : b.x + b.w - q.w + q.ax + 64) as i32;
            q.y = (q.ay >= 0 ? b.y + q.ay : b.y + b.h - q.h + q.ay + 64) as i32;
        } else if b.dir == COLUMN {
            let spread = b.main == BETWEEN && k > 1 ? (extra * at / (k - 1)) >> 6 << 6 : 0;
            let slack = max(wide - q.w as long, 0);
            q.x = (x + (align == CENTER ? slack / 2 >> 6 << 6 : align == END ? slack : 0)) as i32;
            q.y = (y + lead + along + spread) as i32;
            along += q.h as long + gap;
        } else if b.dir == GRID || wraps {
            if b.dir == GRID ? at % cols == 0 : line_w > 0 && line_w + gap + q.w as long > wide {
                if at > 0 { line_y += line_h + gap; }
                line_h = row_height(c, b.dir == GRID ? cols : 0, wide, gap);
                line_w = 0;
            } else if at == 0 { line_h = row_height(c, 0, wide, gap); }
            if b.dir == GRID {
                q.x = (x + ((wide + gap) * (at % cols) / cols >> 6 << 6)) as i32;
                q.h = (q.mh == FIXED ? q.fh as long : line_h) as i32;
                q.y = (y + line_y) as i32;
            } else {
                q.x = (x + line_w + (line_w > 0 ? gap : 0)) as i32;
                q.h = q.fh;
                q.y = (y + line_y + (align == START ? 0 : align == END ? line_h - q.h as long : middle(line_h, q.h as long))) as i32;
                line_w += q.w as long + (line_w > 0 ? gap : 0);
            }
        } else {
            // a row, or a stack: the height is the container's to give
            let h = q.fh as long;
            if q.mh == PERCENT { h = clamp((room * q.sh as long / 100) >> 6 << 6, q.minh as long, q.maxh as long); }
            else if q.mh == GROW || (q.mh == FIT && align == STRETCH) { h = clamp(room, q.kh as long, q.maxh as long); }
            else if h > room { h = max(room, q.kh as long); }
            q.h = h as i32;
            q.y = (y + (align == CENTER ? (room - h) / 2 >> 6 << 6 : align == END ? room - h : 0)) as i32;
            if b.dir == ROW {
                let spread = b.main == BETWEEN && k > 1 ? (extra * at / (k - 1)) >> 6 << 6 : 0;
                q.x = (x + lead + along + spread) as i32;
                along += q.w as long + gap;
            } else {
                let side = b.main as long;
                let slack = max(wide - q.w as long, 0);
                q.x = (x + (side == CENTER ? slack / 2 >> 6 << 6 : side == END ? slack : 0)) as i32;
            }
        }
        if q.flags & FLOAT == 0 { at++; }
        c = q.next as long;
    }
}

// The height of the grid row (cols > 0) or wrapped line that starts with child c.
def row_height(c: long, cols: long, wide: long, gap: long) -> long {
    let h = 0;
    let k = 0;
    let used = 0;
    let i = c;
    while i >= 0 {
        let q = box(i);
        if q.flags & FLOAT == 0 {
            if cols > 0 ? k >= cols : used > 0 && used + gap + q.w as long > wide { return h }
            used += q.w as long + (used > 0 ? gap : 0);
            h = max(h, q.fh as long);
            k++;
        }
        i = q.next as long;
    }
    h
}

def place_layer(b: Box) -> void {
    let h = min(b.fh as long, win_h - edge * 2);
    let w = b.w as long;
    let x = edge;
    let y = edge;
    if b.place == FILL { x = 0; y = 0; h = win_h; }
    else if b.place == MIDDLE { x = middle(win_w, w); y = middle(win_h, h) * 7 / 8 >> 6 << 6; }
    else if b.place == CORNER { x = win_w - w - edge; y = win_h - h - edge; }
    else if b.place == POINT || b.anchor < 0 { x = b.ax as long; y = b.ay as long; if y + h > win_h - edge { y -= h; } }
    else {
        let a = box(b.anchor as long);
        let ax = a.x as long;
        let ay = a.y as long;
        let far = b.ay as long;
        if b.place == SIDE {
            x = ax + a.w as long + far;
            y = ay;
            if x + w > win_w - edge { x = ax - w - far; }
        } else if b.place == ABOVE {
            x = ax + ((a.w as long - w) / 2 >> 6 << 6);
            y = ay - h - far;
            if y < edge { y = ay + a.h as long + far; }
        } else {
            x = ax;
            y = ay + a.h as long + far;
            if y + h > win_h - edge && ay - h - far >= edge { y = ay - h - far; }
        }
    }
    if b.place != FILL {
        x = clamp(x, edge, win_w - w - edge);
        y = clamp(y, edge, win_h - h - edge);
    }
    b.h = h as i32;
    b.x = x as i32;
    b.y = y as i32;
}
