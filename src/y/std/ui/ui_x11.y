// std/ui/ui_x11.y -- a window on an X server, spoken directly over its socket: no
// libX11, no allocation. Input, clipboard, themed cursors, the display's scale.
import std.env;
import ui_mem as mem;
import ui_event as ev;
import std.syslib as dl;
import ui_uri as uri;

export { open, pump, wait, present, close, set_title, set_cursor, copy, paste, dropped_files, window_id, root_visual, alive };

const TXMAX = 262144;
const RXMAX = 1572864;
embed KEYS from "assets/keys.bin";
let TX: [byte] = [];
let RX: [byte] = [];
let tn = 0;                             // bytes in TX
let rn = 0;                             // bytes in RX, those from `rp` on unread
let rp = 0;
let fd = -1;
let down = true;
let win = 0;
let gc = 0;
let root = 0;
let visual = 0;
let depth = 24;
let ids = 0;
let maxreq = 65535;
let kmin = 8;
let kmax = 255;
let kpk = 0;
let SYMS: [long; 4096] = [0; 4096];
let remap = false;                      // the keyboard layout changed
let dead = -1;                          // the accent waiting for its letter
let repeat = false;
let pasted = false;                     // a selection arrived, not read yet
let width = 0;
let height = 0;
let scale = 64;
let at_protocols = 0;
let at_delete = 0;
let at_clipboard = 0;
let at_utf8 = 0;
let at_targets = 0;
let at_prop = 0;
let at_drop = 0;
let at_xdnd_aware = 0;
let at_xdnd_enter = 0;
let at_xdnd_position = 0;
let at_xdnd_status = 0;
let at_xdnd_leave = 0;
let at_xdnd_drop = 0;
let at_xdnd_finished = 0;
let at_xdnd_selection = 0;
let at_xdnd_action_copy = 0;
let at_xdnd_typelist = 0;
let at_uri_list = 0;
let CLIP: [byte] = [];                  // what we own on the clipboard
let clip_n = 0;
let DROP: [byte] = [];                  // raw text/uri-list payloads waiting for dropped_files
let drop_n = 0;
let xdnd_src = 0;
let xdnd_ok = false;
let xdnd_probe = false;
let xdnd_checking = false;
let xdnd_pos = false;
let xdnd_pending_drop = false;
let xdnd_pending_src = 0;
let xdnd_pending_time = 0;
let drop_active = false;
let drop_src = 0;
let xdnd_notify = false;
let xdnd_prop = 0;

def alive() -> bool { !down }
/** The window's X id, usable from any other connection to the same server. */
def window_id() -> long { win }
def root_visual() -> long { visual }

// ---------------------------------------------------------------- the wire ----

def t8(v: long) -> void { TX[tn] = v as byte; tn++; }
def t16(v: long) -> void { t8(v & 255); t8((v >> 8) & 255); }
def t32(v: long) -> void { t16(v & 0xffff); t16((v >> 16) & 0xffff); }
def tpad() -> void { while tn & 3 != 0 { t8(0) } }
def tstr(s: str) -> void { for c in s { t8(c as long) } tpad(); }
def req(op: long, data: long, words: long) -> void { tn = 0; t8(op); t8(data); t16(words); }

def r8(o: long) -> long { mem.load8(mem.addr(RX) + rp + o) }
def r16(o: long) -> long { r8(o) | (r8(o + 1) << 8) }
def r32(o: long) -> long { r16(o) | (r16(o + 2) << 16) }
def s16(o: long) -> long { let v = r16(o); v >= 32768 ? v - 65536 : v }

def send_at(p: long, n: long) -> bool {
    let off = 0;
    while off < n && !down {
        let q: *byte = ptr_from(p + off);
        let k = os_call("y_os_send", fd, q, n - off, 16384);
        if k == -4 { continue; }
        if k == -11 { wait_fd(4, 1000); continue; }
        if k <= 0 { hang_up(); return false }
        off += k;
    };
    !down
}
def send() -> bool { send_at(mem.addr(TX), tn) }

def hang_up() -> void {
    if !down {
        down = true;
        os_call("y_os_closesocket", fd);
        ev.push(ev.CLOSE);
    }
}

let PFD: [long; 1] = [0; 1];
def wait_fd(events: long, ms: long) -> bool {
    PFD[0] = fd | (events << 32);
    os_call("y_os_poll", &PFD[0], 1, ms) > 0
}

// Read what the server has sent, waiting up to `ms` for the first byte.
def more(ms: long) -> void {
    if down || !wait_fd(1, ms) { return; }
    if rp > 0 && (rp == rn || rn > RXMAX / 2) {
        let base = mem.addr(RX);
        for i in 0..rn - rp { mem.store8(base + i, mem.load8(base + rp + i)) }
        rn -= rp;
        rp = 0;
    }
    if rn >= RXMAX { hang_up(); return; }
    let n = os_call("y_os_recv", fd, &RX[rn], RXMAX - rn);
    if n == -4 || n == -11 { return; }
    if n <= 0 { hang_up(); return; }
    rn += n;
}

// The length of the packet at the front, or 0 while it is incomplete.
def packet() -> long {
    if rn - rp < 32 { return 0 }
    let t = r8(0);
    let need = t == 1 || t & 127 == 35 ? 32 + 4 * r32(4) : 32;
    rn - rp < need ? 0 : need
}

// Wait for the reply to the last request, handling events that come first. Its
// bytes are at the front of RX until `rp` moves on: the length, or 0 on an error.
def reply() -> long {
    let until = clock_us() + 3000000;
    while !down && clock_us() < until {
        let need = packet();
        if need > 0 {
            let t = r8(0);
            if t == 1 { return need }
            if t != 0 { dispatch(); }
            rp += need;
            if t == 0 { return 0 }
        } else { more(100); }
    }
    0
}

def atom(name: str) -> long {
    req(16, 0, 2 + (len(name) + 3) / 4);
    t16(len(name));
    t16(0);
    tstr(name);
    send();
    let n = reply();
    if n == 0 { return 0 }
    let v = r32(8);
    rp += n;
    v
}

def property_text(prop: long, kind: long, s: str) -> void {
    let n = min(len(s), 4096);
    req(18, 0, 6 + (n + 3) / 4);
    t32(win);
    t32(prop);
    t32(kind);
    t8(8);
    t8(0);
    t16(0);
    t32(n);
    for i in 0..n { t8(s[i] as long) }
    tpad();
    send();
}

def property_atom(prop: long, kind: long, value: long) -> void {
    req(18, 0, 7);
    t32(win);
    t32(prop);
    t32(kind);
    t8(32);
    t8(0);
    t16(0);
    t32(1);
    t32(value);
    send();
}

// -------------------------------------------------------------------- keys ----

def vk(sym: long) -> long {
    if sym >= 97 && sym <= 122 { return sym - 32 }
    if sym >= 48 && sym <= 57 || sym >= 65 && sym <= 90 || sym == 32 { return sym }
    if sym >= 0xffbe && sym <= 0xffc9 { return 112 + sym - 0xffbe }
    if sym >= 0xffb0 && sym <= 0xffb9 { return 96 + sym - 0xffb0 }
    match sym {
        59 => 186, 61 => 187, 44 => 188, 45 => 189, 46 => 190, 47 => 191, 96 => 192,
        91 => 219, 92 => 220, 93 => 221, 39 => 222,
        0xff08 => 8, 0xff09 => 9, 0xfe20 => 9, 0xff0d => 13, 0xff8d => 13, 0xff1b => 27,
        0xff50 => 36, 0xff51 => 37, 0xff52 => 38, 0xff53 => 39, 0xff54 => 40,
        0xff55 => 33, 0xff56 => 34, 0xff57 => 35, 0xff63 => 45, 0xffff => 46,
        0xff95 => 36, 0xff96 => 37, 0xff97 => 38, 0xff98 => 39, 0xff99 => 40,
        0xff9a => 33, 0xff9b => 34, 0xff9c => 35, 0xff9f => 46,
        0xffe1 => 16, 0xffe2 => 16, 0xffe3 => 17, 0xffe4 => 17, 0xffe9 => 18, 0xffea => 18,
        _ => 0
    }
}

// Does Caps Lock change it? Latin letters do, and the alphabets past Latin-1.
def cased(sym: long) -> bool {
    sym >= 97 && sym <= 122 || sym >= 0xe0 && sym <= 0xfe && sym != 0xf7 || sym >= 0x1a1 && sym < 0x800 || sym >= 0x1000100
}

def keysym(code: long, shift: bool, caps: bool, group: long) -> long {
    if kpk <= 0 || code < kmin || code > kmax { return 0 }
    let base = (code - kmin) * kpk;
    let g = group > 0 && kpk >= 4 && SYMS[base + 2] != 0 ? 2 : 0;
    if group == 2 && kpk >= 6 && SYMS[base + 4] != 0 { g = 4 }
    let low = SYMS[base + g];
    let high = kpk > g + 1 ? SYMS[base + g + 1] : 0;
    let sym = shift && high != 0 ? high : low;
    if caps && high != 0 && cased(low) { sym = shift ? low : high }
    sym
}

// The character for a key of KEYS (src/tools/ui/mkkeys.y), 0 when it has none.
def look(key: long) -> long {
    let lo = 0;
    let hi = len(KEYS) / 4;
    while lo < hi {
        let m = (lo + hi) / 2;
        let k = KEYS[m * 4] as long | (KEYS[m * 4 + 1] as long << 8);
        if k == key { return KEYS[m * 4 + 2] as long | (KEYS[m * 4 + 3] as long << 8) }
        if k < key { lo = m + 1 } else { hi = m }
    };
    0
}

def text_of(sym: long) -> long {
    if sym >= 32 && sym <= 126 || sym >= 160 && sym <= 255 { return sym }
    if sym >= 0x1000100 && sym <= 0x110ffff { return sym - 0x1000000 }
    if sym >= 0xffb0 && sym <= 0xffb9 { return 48 + sym - 0xffb0 }
    if sym > 255 && sym < 0x8000 { return look(sym) }
    match sym { 0xffaa => 42, 0xffab => 43, 0xffad => 45, 0xffae => 46, 0xffaf => 47, _ => 0 }
}

// A letter after a dead key joins its accent; anything else comes after it.
def typed(ch: long, mods: long) -> void {
    if dead >= 0 {
        let one = look(0x8000 | (dead << 8) | (ch < 128 ? ch : 0));
        if one == 0 { ev.push(ev.TEXT, look(0x8020 | (dead << 8)), mods); }
        dead = -1;
        if one != 0 { ch = one }
    }
    ev.push(ev.TEXT, ch, mods);
}

// Ask which symbols the keys make. Key presses that are waiting already were made
// with the new layout, so the answer is taken from behind them.
def read_keys() -> void {
    remap = false;
    req(101, 0, 2);
    t8(kmin);
    t8(kmax - kmin + 1);
    t16(0);
    send();
    let until = clock_us() + 3000000;
    let o = 0;
    while !down && clock_us() < until {
        let have = rn - rp - o;
        let t = have >= 32 ? r8(o) : 0;
        let need = t == 1 || t & 127 == 35 ? 32 + 4 * r32(o + 4) : 32;
        if have < need { more(100); }
        else if t == 1 {
            kpk = r8(o + 1);
            for i in 0..min((need - 32) / 4, 4096) { SYMS[i] = r32(o + 32 + 4 * i) }
            let base = mem.addr(RX) + rp + o;
            for i in 0..have - need { mem.store8(base + i, mem.load8(base + need + i)) }
            rn -= need;
            return;
        } else { o += need; }
    }
}

def mods_of(state: long) -> long {
    let m = 0;
    if state & 1 != 0 { m |= ev.SHIFT }
    if state & 4 != 0 { m |= ev.CTRL }
    if state & 8 != 0 { m |= ev.ALT }
    if state & 64 != 0 { m |= ev.SUPER }
    m
}

// ------------------------------------------------------------------ events ----

def dispatch() -> void {
    let t = r8(0) & 127;
    if t == 2 || t == 3 {
        let code = r8(1);
        let state = r16(28);
        let key = vk(keysym(code, false, false, 0));
        let mods = mods_of(state);
        let bit = key == 16 ? ev.SHIFT : key == 17 ? ev.CTRL : key == 18 ? ev.ALT : 0;
        if t == 3 {
            // an auto-repeat is a release and a press with one timestamp
            if rn - rp < 64 { more(0); }
            if rn - rp >= 64 && r8(32) & 127 == 2 && r8(33) == code && r32(36) == r32(4) { repeat = true; return; }
            ev.push(ev.KEY, key, 0, mods & ~bit, 0);
            return;
        }
        ev.push(ev.KEY, key, 1, mods | bit, repeat ? 1 : 0);
        repeat = false;
        // AltGr (Mod5) picks the third level; bits 13..14 are the layout group
        let level = state & 128 != 0 ? 2 : (state >> 13) & 3 != 0 ? 1 : 0;
        let sym = keysym(code, state & 1 != 0, state & 2 != 0, level);
        let ch = text_of(sym);
        if mods & (ev.CTRL | ev.SUPER) == 0 && (mods & ev.ALT == 0 || level == 2) {
            if sym >= 0xfe50 && sym <= 0xfe5c && dead < 0 { dead = sym - 0xfe50; }
            else if sym >= 0xfe50 && sym <= 0xfe5c { typed(32, mods); }
            else if ch != 0 { typed(ch, mods); }
            else if key == 27 || key == 8 { dead = -1; }
        }
    } else if t == 4 || t == 5 {
        let b = r8(1);
        let x = s16(24);
        let y = s16(26);
        if b >= 1 && b <= 3 { ev.push(ev.BUTTON, x, y, b == 1 ? ev.LEFT : b == 2 ? ev.MIDDLE : ev.RIGHT, t == 4 ? 1 : 0); }
        else if t == 4 {
            let step = 56 * 64;                 // 1/64 logical pixels
            if r16(28) & 1 != 0 && b <= 5 { b += 2 }
            if b == 4 { ev.push(ev.WHEEL, x, y, 0, -step); }
            else if b == 5 { ev.push(ev.WHEEL, x, y, 0, step); }
            else if b == 6 { ev.push(ev.WHEEL, x, y, -step, 0); }
            else if b == 7 { ev.push(ev.WHEEL, x, y, step, 0); }
        }
    } else if t == 6 { ev.push(ev.MOVE, s16(24), s16(26)); }
    else if t == 8 { if r8(30) == 0 { ev.push(ev.MOVE, -1, -1); } }
    else if t == 9 || t == 10 { ev.push(ev.FOCUS, t == 9 ? 1 : 0); }
    else if t == 12 { ev.push(ev.EXPOSE); }
    else if t == 22 {
        let w = r16(20);
        let h = r16(22);
        if w != width || h != height {
            width = w;
            height = h;
            ev.push(ev.RESIZE, w, h, scale);
        }
    } else if t == 33 {
        let msg = r32(8);
        if msg == at_protocols {
            if r32(12) == at_delete { ev.push(ev.CLOSE); }
        } else if msg == at_xdnd_enter {
            xdnd_enter(r32(12), r32(16), r32(20), r32(24), r32(28));
        } else if msg == at_xdnd_position {
            xdnd_position(r32(12));
        } else if msg == at_xdnd_drop {
            xdnd_drop(r32(12), r32(20));
        } else if msg == at_xdnd_leave {
            xdnd_leave(r32(12));
        }
    } else if t == 30 { give_selection(); }
    else if t == 31 {
        if r32(8) == win && r32(12) == at_xdnd_selection {
            if drop_active { xdnd_prop = r32(20); xdnd_notify = true; }
        } else { pasted = r32(20) != 0; }
    }
    else if t == 34 { if r8(4) == 1 { remap = true; } }
}

/** Move everything the server has sent into the event queue. */
def pump() -> void {
    if down { return; }
    more(0);
    let need = packet();
    while need > 0 && !down {
        dispatch();
        rp += need;
        if remap { read_keys(); }
        if pasted { take_selection(); }
        if xdnd_probe { read_xdnd_types(); }
        if xdnd_notify { take_drop(); }
        need = packet();
        if need == 0 { more(0); need = packet(); }
    }
}

/** Sleep until the server has something to say, at most `ms`. */
def wait(ms: long) -> void { if packet() == 0 && !down { wait_fd(1, ms); } }

// --------------------------------------------------------------- clipboard ----

/** Put `n` bytes of UTF-8 at `p` on the clipboard. */
def copy(p: long, n: long) -> void {
    clip_n = min(n, ev.PASTE_MAX);
    mem.room(CLIP, max(1, clip_n));
    let to = mem.addr(CLIP);
    for i in 0..clip_n { mem.store8(to + i, mem.load8(p + i)) }
    req(22, 0, 4);
    t32(win);
    t32(at_clipboard);
    t32(0);
    send();
}

/** Ask for the clipboard: the text comes back as a PASTE event. */
def paste() -> void {
    req(24, 0, 6);
    t32(win);
    t32(at_clipboard);
    t32(at_utf8);
    t32(at_prop);
    t32(0);
    send();
}

// SelectionRequest: another client pastes what we copied.
def give_selection() -> void {
    let time = r32(4);
    let who = r32(12);
    let sel = r32(16);
    let target = r32(20);
    let prop = r32(24);
    if prop == 0 { prop = target }
    if target == at_targets {
        req(18, 0, 8);
        t32(who);
        t32(prop);
        t32(4);
        t8(32);
        t8(0);
        t16(0);
        t32(2);
        t32(at_targets);
        t32(at_utf8);
        send();
    } else if target == at_utf8 || target == 31 {
        let n = min(clip_n, 200000);
        req(18, 0, 6 + (n + 3) / 4);
        t32(who);
        t32(prop);
        t32(target);
        t8(8);
        t8(0);
        t16(0);
        t32(n);
        for i in 0..n { t8(CLIP[i] as long) }
        tpad();
        send();
    } else { prop = 0 }
    req(25, 0, 11);
    t32(who);
    t32(0);
    t8(31);
    t8(0);
    t16(0);
    t32(time);
    t32(who);
    t32(sel);
    t32(target);
    t32(prop);
    while tn < 44 { t8(0) }
    send();
}

// After a SelectionNotify: the text we asked for is in our property.
def take_selection() -> void {
    pasted = false;
    req(20, 1, 6);
    t32(win);
    t32(at_prop);
    t32(0);
    t32(0);
    t32(262144);
    send();
    let n = reply();
    if n == 0 { return; }
    if r8(1) == 8 {
        ev.paste_begin();
        for i in 0..min(r32(16), n - 32) { ev.paste_byte(r8(32 + i)) }
        ev.push(ev.PASTE);
    }
    rp += n;
}

// ------------------------------------------------------------------- drops ----
//
// X11 XDND v5 target for text/uri-list only. We advertise XdndAware on our
// window, answer XdndPosition with accept/Copy, convert XdndSelection on drop,
// and keep received URI-list bytes until dropped_files() hands out paths.

const DROP_MAX = 4194304;

def send_client_msg(dst: long, kind: long, d0: long, d1: long, d2: long, d3: long, d4: long) -> void {
    req(25, 0, 11);
    t32(dst);
    t32(0);
    t8(33);
    t8(32);
    t16(0);
    t32(dst);
    t32(kind);
    t32(d0);
    t32(d1);
    t32(d2);
    t32(d3);
    t32(d4);
    send();
}

def send_xdnd_status(src: long, ok: bool) -> void {
    send_client_msg(src, at_xdnd_status, win, ok ? 3 : 0, 0, 0, ok ? at_xdnd_action_copy : 0);
}

def send_xdnd_finished(src: long, ok: bool) -> void {
    send_client_msg(src, at_xdnd_finished, win, ok ? 1 : 0, ok ? at_xdnd_action_copy : 0, 0, 0);
}

def xdnd_enter(src: long, info: long, t0: long, t1: long, t2: long) -> void {
    xdnd_src = src;
    xdnd_ok = t0 == at_uri_list || t1 == at_uri_list || t2 == at_uri_list;
    xdnd_pos = false;
    xdnd_pending_drop = false;
    xdnd_probe = !xdnd_ok && info & 1 != 0 && src != 0;
}

def xdnd_position(src: long) -> void {
    if src == 0 || src != xdnd_src { return; }
    if xdnd_probe || xdnd_checking { xdnd_pos = true; return; }
    send_xdnd_status(src, xdnd_ok);
}

def xdnd_drop(src: long, time: long) -> void {
    if src == 0 || src != xdnd_src { return; }
    if xdnd_probe || xdnd_checking {
        xdnd_pending_drop = true;
        xdnd_pending_src = src;
        xdnd_pending_time = time;
        return;
    }
    if !xdnd_ok { send_xdnd_finished(src, false); return; }
    start_drop(src, time);
}

def xdnd_leave(src: long) -> void {
    if src != xdnd_src || drop_active || xdnd_pending_drop { return; }
    xdnd_src = 0;
    xdnd_ok = false;
    xdnd_probe = false;
    xdnd_pos = false;
}

def start_drop(src: long, time: long) -> void {
    drop_active = true;
    drop_src = src;
    req(24, 0, 6);
    t32(win);
    t32(at_xdnd_selection);
    t32(at_uri_list);
    t32(at_drop);
    t32(time);
    send();
}

def read_xdnd_types() -> void {
    if !xdnd_probe { return; }
    xdnd_probe = false;
    let src = xdnd_src;
    if src == 0 { return; }
    xdnd_checking = true;
    req(20, 0, 6);
    t32(src);
    t32(at_xdnd_typelist);
    t32(4);
    t32(0);
    t32(256);
    send();
    let n = reply();
    if n != 0 {
        if r8(1) == 32 && src == xdnd_src {
            let count = min(r32(16), 256);
            for i in 0..count { if r32(32 + i * 4) == at_uri_list { xdnd_ok = true; } }
        }
        rp += n;
    }
    xdnd_checking = false;
    if xdnd_pending_drop {
        let src = xdnd_pending_src;
        let time = xdnd_pending_time;
        xdnd_pending_drop = false;
        if src == xdnd_src && xdnd_ok && !down { start_drop(src, time); }
        else { send_xdnd_finished(src, false); }
    } else if xdnd_pos && !xdnd_probe && xdnd_src != 0 {
        xdnd_pos = false;
        send_xdnd_status(xdnd_src, xdnd_ok);
    }
}

def store_drop(n: long) -> bool {
    if n <= 0 { return false; }
    let at = drop_n;
    let sep = at > 0 ? 1 : 0;
    if at + sep + n > DROP_MAX { return false; }
    mem.room(DROP, at + sep + n);
    if sep > 0 { DROP[at] = 10 as byte; at++; }
    for i in 0..n { DROP[at + i] = r8(32 + i) as byte; }
    drop_n = at + n;
    true
}

def take_drop() -> void {
    xdnd_notify = false;
    let prop = xdnd_prop;
    xdnd_prop = 0;
    if !drop_active { return; }
    drop_active = false;
    let src = drop_src;
    if prop == 0 { send_xdnd_finished(src, false); return; }
    req(20, 1, 6);
    t32(win);
    t32(prop);
    t32(0);
    t32(0);
    t32(262144);
    send();
    let n = reply();
    let took = false;
    if n != 0 {
        let bytes = r32(16);
        // bytes_after > 0 means the server holds more than we asked for:
        // reject the whole payload rather than store a clipped path.
        if r8(1) == 8 && r32(12) == 0 && bytes > 0 && bytes <= n - 32 {
            if store_drop(bytes) { took = true; }
        }
        rp += n;
    }
    send_xdnd_finished(src, took);
    if took { ev.push(ev.DROP); }
}

/** Local paths from files dropped onto the window since the last call. */
def dropped_files() -> [str] {
    if drop_n == 0 { return []; }
    let raw = DROP[0:drop_n];
    drop_n = 0;
    uri.parse_list(from_bytes(raw))
}

// ----------------------------------------------------------------- opening ----

// MIT-MAGIC-COOKIE-1 for display `num`: 16 bytes appended to TX, or false. The
// file is a list of (family, address, number, name, data), each length-prefixed.
def put_cookie(num: long) -> bool {
    let auth = env.get("XAUTHORITY") ?? (env.get("HOME") ?? "") + "/.Xauthority";
    let f = os_call("y_os_openat", -100, auth, len(auth), 524288, 0);
    if f < 0 { return false }
    let n = 0;
    while n < 65536 {
        let k = os_call("y_os_read", f, &RX[n], 65536 - n);
        if k <= 0 { break }
        n += k;
    }
    os_call("y_os_close", f);
    let p = 0;
    while p + 4 <= n {
        p += 2;
        let match_num = false;
        let match_name = false;
        for field in 0..4 {
            if p + 2 > n { return false }
            let l = (RX[p] as long) << 8 | RX[p + 1] as long;
            p += 2;
            if p + l > n { return false }
            if field == 1 {
                let v = 0;
                for i in 0..l { v = v * 10 + RX[p + i] as long - 48 }
                match_num = l == 0 || v == num;
            } else if field == 2 { match_name = l == 18; }
            else if field == 3 && match_num && match_name && l == 16 {
                for i in 0..16 { t8(RX[p + i] as long) }
                return true
            }
            p += l;
        }
    }
    false
}

def display_number() -> long {
    let display = env.get("DISPLAY") ?? "";
    let colon = 0;
    while colon < len(display) && display[colon] != ':' { colon++; }
    // "host:0" is a TCP display; ":0" and "unix:0" are the local socket
    if colon != 0 && (colon != 4 || display[0] != 'u') { return -1 }
    let n = -1;
    for i in colon + 1..len(display) {
        let c = display[i] as long;
        if c < 48 || c > 57 { break }
        n = max(n, 0) * 10 + c - 48;
    }
    n
}

let SA: [byte; 112] = [0; 112];

def dial(num: long) -> bool {
    fd = os_call("y_os_socket", 1, 524289, 0);
    if fd < 0 { return false }
    let path = "/tmp/.X11-unix/X" + num as str;
    SA[0] = 1;
    for i in 0..len(path) { SA[2 + i] = path[i] }
    SA[2 + len(path)] = 0;
    if os_call("y_os_connect", fd, &SA[0], 2 + len(path)) < 0 { os_call("y_os_closesocket", fd); return false }
    down = false;
    rn = 0;
    rp = 0;
    true
}

// The scale the desktop asks for: Xft.dpi in the root window's RESOURCE_MANAGER.
def find_scale() -> long {
    let override = env.get("UI_SCALE") ?? "";
    if len(override) > 0 { if let some(f) = override to float { return clamp((f * 64.0) as long, 32, 512) } }
    req(20, 0, 6);
    t32(root);
    t32(23);
    t32(31);
    t32(0);
    t32(16384);
    send();
    let n = reply();
    if n == 0 { return 64 }
    let l = min(r32(16), n - 32);
    let key = "Xft.dpi:";
    let dpi = 0;
    for i in 0..l - len(key) {
        let k = 0;
        while k < len(key) && r8(32 + i + k) == key[k] as long { k++; }
        if k == len(key) {
            let p = i + k;
            while p < l && (r8(32 + p) == 32 || r8(32 + p) == 9) { p++; }
            while p < l && r8(32 + p) >= 48 && r8(32 + p) <= 57 { dpi = dpi * 10 + r8(32 + p) - 48; p++; }
        }
    }
    rp += n;
    dpi < 48 || dpi > 768 ? 64 : dpi * 64 / 96
}

/** Open a window of w x h logical pixels. False without an X server. */
def open(title: str, w: long, h: long) -> bool {
    let num = display_number();
    if num < 0 || !dial(num) { return false }
    mem.room(TX, TXMAX);
    mem.room(RX, RXMAX);
    req(108, 0, 11);
    t16(0);
    t16(18);
    t16(16);
    t16(0);
    tstr("MIT-MAGIC-COOKIE-1");
    if !put_cookie(num) {
        req(108, 0, 11);
        for i in 0..4 { t16(0) }
    }
    rn = 0;
    send();
    let until = clock_us() + 5000000;
    while rn < 8 && !down && clock_us() < until { more(100) }
    if rn < 8 || RX[0] != 1 { hang_up(); return false }
    let total = 8 + 4 * r16(6);
    while rn < total && !down && clock_us() < until { more(100) }
    if rn < total { hang_up(); return false }
    ids = r32(12);
    maxreq = r16(26);
    kmin = r8(34);
    kmax = r8(35);
    let screen = 40 + ((r16(24) + 3) & -4) + r8(29) * 8;
    root = r32(screen);
    visual = r32(screen + 32);
    depth = r8(screen + 38);
    let sw = r16(screen + 20);
    let sh = r16(screen + 22);
    rp = total;
    win = ids | 1;
    gc = ids | 2;
    scale = find_scale();
    width = min(w * scale / 64, sw);
    height = min(h * scale / 64, sh);
    req(1, 0, 9);
    t32(win);
    t32(root);
    t16(0);
    t16(0);
    t16(width);
    t16(height);
    t16(0);
    t16(1);
    t32(visual);
    t32(0x800);
    // keys, buttons, enter/leave, motion, exposure, structure, focus
    t32(1 | 2 | 4 | 8 | 32 | 64 | 32768 | 131072 | 2097152);
    send();
    req(55, 0, 4);
    t32(gc);
    t32(win);
    t32(0);
    send();
    at_protocols = atom("WM_PROTOCOLS");
    at_delete = atom("WM_DELETE_WINDOW");
    at_clipboard = atom("CLIPBOARD");
    at_utf8 = atom("UTF8_STRING");
    at_targets = atom("TARGETS");
    at_prop = atom("UI_PASTE");
    at_drop = atom("UI_DROP");
    at_xdnd_aware = atom("XdndAware");
    at_xdnd_enter = atom("XdndEnter");
    at_xdnd_position = atom("XdndPosition");
    at_xdnd_status = atom("XdndStatus");
    at_xdnd_leave = atom("XdndLeave");
    at_xdnd_drop = atom("XdndDrop");
    at_xdnd_finished = atom("XdndFinished");
    at_xdnd_selection = atom("XdndSelection");
    at_xdnd_action_copy = atom("XdndActionCopy");
    at_xdnd_typelist = atom("XdndTypeList");
    at_uri_list = atom("text/uri-list");
    drop_n = 0;
    xdnd_src = 0;
    xdnd_probe = false;
    xdnd_checking = false;
    xdnd_pos = false;
    xdnd_pending_drop = false;
    drop_active = false;
    xdnd_notify = false;
    property_atom(at_xdnd_aware, 4, 5);
    req(18, 0, 7);
    t32(win);
    t32(at_protocols);
    t32(4);
    t8(32);
    t8(0);
    t16(0);
    t32(1);
    t32(at_delete);
    send();
    set_title(title);
    read_keys();
    req(8, 0, 2);
    t32(win);
    send();
    ev.push(ev.RESIZE, width, height, scale);
    !down
}

def set_title(s: str) -> void {
    if down { return; }
    property_text(39, 31, s);
    property_text(atom("_NET_WM_NAME"), at_utf8, s);
}

def close() -> void {
    if down { return; }
    req(4, 0, 2);
    t32(win);
    send();
    down = true;
    os_call("y_os_closesocket", fd);
}

// ----------------------------------------------------------------- cursors ----

let CUR: [long; 8] = [0; 8];
let shape = 0;
let xdpy = 0;

// The desktop's own cursors come from libXcursor when libraries can be opened;
// the server's built-in cursor font otherwise.
def make_cursor(i: long) -> long {
    let name = match i { 1 => "hand2", 2 => "xterm", 3 => "sb_h_double_arrow", 4 => "sb_v_double_arrow", 5 => "fleur", 6 => "crossed_circle", _ => "left_ptr" };
    if dl.ready() {
        if xdpy == 0 {
            let f = dl.sym("libX11.so.6", "XOpenDisplay");
            if f != 0 { xdpy = dl.call1(f, 0); }
        }
        let load = dl.sym("libXcursor.so.1", "XcursorLibraryLoadCursor");
        if xdpy != 0 && load != 0 {
            let c = dl.call2(load, xdpy, dl.cstr(name));
            if c != 0 { dl.call2(dl.sym("libX11.so.6", "XFlush"), xdpy, 0); return c }
        }
    }
    let g = match i { 1 => 60, 2 => 152, 3 => 108, 4 => 116, 5 => 52, 6 => 88, _ => 68 };
    let font = ids | 8;
    req(45, 0, 5);
    t32(font);
    t16(6);
    t16(0);
    tstr("cursor");
    send();
    let c = ids | (16 + i);
    req(94, 0, 8);
    t32(c);
    t32(font);
    t32(font);
    t16(g);
    t16(g + 1);
    t16(0);
    t16(0);
    t16(0);
    t16(0xffff);
    t16(0xffff);
    t16(0xffff);
    send();
    req(46, 0, 2);
    t32(font);
    send();
    c
}

/** 0 arrow, 1 hand, 2 text, 3 left-right, 4 up-down, 5 move, 6 not allowed. */
def set_cursor(i: long) -> void {
    if down || i == shape { return; }
    shape = i;
    if CUR[i] == 0 { CUR[i] = make_cursor(i); }
    req(2, 0, 4);
    t32(win);
    t32(0x4000);
    t32(CUR[i]);
    send();
}

// ----------------------------------------------------------------- picture ----

/** Show the rectangle of a 0xXXRRGGBB buffer `stride` pixels wide. */
def present(pixels: long, stride: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let w = x1 - x0;
    if down || w <= 0 { return; }
    let per = min((maxreq - 6) * 4, TXMAX - 64) / (w * 4);
    let y = y0;
    while y < y1 && per > 0 {
        let n = min(per, y1 - y);
        req(72, 2, 6 + w * n);
        t32(win);
        t32(gc);
        t16(w);
        t16(n);
        t16(x0);
        t16(y);
        t8(0);
        t8(depth);
        t16(0);
        if w == stride {
            if !send() || !send_at(pixels + y * stride * 4, w * n * 4) { return; }
        } else {
            let to = mem.addr(TX) + tn;
            for r in 0..n {
                let s: *u32 = ptr_from(pixels + ((y + r) * stride + x0) * 4);
                let d: *u32 = ptr_from(to + r * w * 4);
                let k = w;
                while k > 0 { *d = *s; d += 1; s += 1; k--; }
            }
            if !send_at(mem.addr(TX), tn + w * n * 4) { return; }
        }
        y += n;
    }
}
