// std/snd.y -- play sound through the desktop's audio server, speaking the
// PulseAudio native protocol over its Unix socket (PipeWire's pulse server
// speaks it too), so there is no library and no device node to open.
//
//     import audio;
//     import snd;
//     let s = audio.load("song.flac")!;
//     snd.play(s);                       // blocks until it has been heard
//
//     let st = snd.open(44100, 2, "my app")!;   // or stream it
//     snd.write(st, pcm_bytes);
//     snd.drain(st);
//     snd.close(st);
//
// The server is `$PULSE_SERVER` (`unix:/path` or `/path`), else
// `$XDG_RUNTIME_DIR/pulse/native`. The cookie is read from `$PULSE_COOKIE`,
// `~/.config/pulse/cookie` or `~/.pulse-cookie` (zeros if none). Samples are
// signed 16-bit little-endian, the channels interleaved, 1, 2 or 6 channels;
// `audio.Sound.pcm` is exactly that. On Windows there is no such socket: the
// stream goes to the system's own output (waveOut), one block a `write`, which
// returns once the block has been played.
import ipc;
import io;
import net;
import fs;
import env;
import audio;

export {
    Stream, server_path, available, open, write, drain, close, play,
    auth_packet, create_packet, name_packet
};

type Stream = {
    socket: net.Socket?, device: long, chan: long, avail: long,
    tag: long, ok: bool, rate: long, channels: long
};

def be32(d: [byte], p: long) -> long {
    (d[p] << 24) | (d[p + 1] << 16) | (d[p + 2] << 8) | d[p + 3]
};

def u32(o: [byte], v: long) -> long {
    o += ((v >> 24) & 255) as byte;
    o += ((v >> 16) & 255) as byte;
    o += ((v >> 8) & 255) as byte;
    o += v as byte;
    0
};

// The tag-struct pieces of the protocol.
def t_u32(o: [byte], v: long) -> long { o += 76; u32(o, v) };
def t_str(o: [byte], s: str) -> long {
    o += 116;
    o += bytes(s);
    o += 0;
    0
};
def t_null(o: [byte]) -> long { o += 78; 0 };
def t_bool(o: [byte], b: bool) -> long { o += (if (b) { 49 } else { 48 }); 0 };
def t_u8(o: [byte], v: long) -> long { o += 66; o += v as byte; 0 };
def t_arb(o: [byte], d: [byte]) -> long { o += 120; u32(o, d.length); o += d; 0 };
def t_prop(o: [byte], key: str, val: str) -> long {
    t_str(o, key);
    t_u32(o, len(val) + 1);
    let v = bytes(val);
    v += 0;
    t_arb(o, v)
};

/** A control packet: the 20-byte descriptor, then the tag-struct `payload`. */
def packet(payload: [byte]) -> [byte] {
    let o: [byte] = [];
    u32(o, payload.length);
    u32(o, 4294967295);
    u32(o, 0);
    u32(o, 0);
    u32(o, 0);
    o += payload;
    o
};

/** The AUTH command (protocol version 35) carrying `cookie` (256 bytes). */
def auth_packet(cookie: [byte]) -> [byte] {
    let p: [byte] = [];
    t_u32(p, 8);
    t_u32(p, 0);
    t_u32(p, 35);
    t_arb(p, cookie);
    packet(p)
};

/** SET_CLIENT_NAME with the application name `name`. */
def name_packet(tag: long, name: str) -> [byte] {
    let p: [byte] = [];
    t_u32(p, 9);
    t_u32(p, tag);
    p += 80;
    t_prop(p, "application.name", name);
    t_null(p);
    packet(p)
};

def channel_map(p: [byte], ch: long) -> bool {
    p += 109;
    p += ch as byte;
    if (ch == 1) { p += 0; }
    else if (ch == 2) { p += 1; p += 2; }
    else if (ch == 6) { p += 1; p += 2; p += 3; p += 7; p += 5; p += 6; }
    else { return false; };
    true
};

/** CREATE_PLAYBACK_STREAM for 16-bit samples at `rate` with `channels` (1, 2 or
6) channels, the server choosing buffer sizes; an empty array for any other
channel count. */
def create_packet(tag: long, rate: long, channels: long, name: str) -> [byte] {
    let p: [byte] = [];
    t_u32(p, 3);
    t_u32(p, tag);
    p += 97;
    p += 3;
    p += channels as byte;
    u32(p, rate);
    if (!channel_map(p, channels)) { let none_: [byte] = []; return none_; };
    t_u32(p, 4294967295);
    t_null(p);
    t_u32(p, 4294967295);
    t_bool(p, false);
    t_u32(p, 4294967295);
    t_u32(p, 4294967295);
    t_u32(p, 4294967295);
    t_u32(p, 0);
    p += 118;
    p += channels as byte;
    let c = 0;
    while (c < channels) { u32(p, 65536); c = c + 1; };
    let k = 0;
    while (k < 9) { t_bool(p, false); k = k + 1; };
    p += 80;
    t_prop(p, "media.name", name);
    t_null(p);
    k = 0;
    while (k < 7) { t_bool(p, false); k = k + 1; };
    t_u8(p, 0);
    packet(p)
};

/** The server's socket path, or "" if none is configured. */
def server_path() -> str {
    let s = env.get("PULSE_SERVER");
    if (s != none && s! != "") {
        let v = s!;
        if (v.starts_with("unix:")) { return v[5:v.length]; };
        if (v.starts_with("/")) { return v; };
    };
    let r = env.get("XDG_RUNTIME_DIR");
    let path = "";
    if (r != none && r! != "") { path = r! + "/pulse/native"; }
    else { path = "/run/user/" + os_call("y_os_getuid") as str + "/pulse/native"; };
    if (fs.exists(path)) { path } else { "" }
};

/** True if there is audio to play to: the system's own output (Windows), or a
server socket to connect to. */
def available() -> bool { os_call("y_os_audio_devs") > 0 || server_path() != "" };

def cookie() -> [byte] {
    let paths: [str] = [];
    let c = env.get("PULSE_COOKIE");
    if (c != none) { paths += c!; };
    let h = env.get("HOME");
    if (h != none) {
        paths += h! + "/.config/pulse/cookie";
        paths += h! + "/.pulse-cookie";
    };
    foreach (p in paths) {
        let b = io.bytes_option(fs.read(p));
        if (b != none && b!.length >= 256) { return b![0:256]; };
    };
    let z: [byte] = [];
    let i = 0;
    while (i < 256) { z += 0; i = i + 1; };
    z
};

/** Reads one packet: (channel, payload), or none if the connection is gone. */
def read_packet(socket: net.Socket) -> { chan: long, body: [byte] }? {
    let src = net.reader(socket);
    let h = io.bytes_option(io.read_exact(src, 20));
    if (h == none) { return none; };
    let n = be32(h!, 0);
    if (n > 67108864) { return none; };
    let body = io.bytes_option(io.read_exact(src, n));
    if (body == none) { return none; };
    some({ chan: be32(h!, 4), body: body! })
};

/** Handles a command the server sent on its own; returns the reply's tag
(or -1 if it was not a reply to a call). */
def handle(s: Stream, body: [byte]) -> long {
    if (body.length < 5 || body[0] != 76) { return -1; };
    let cmd = be32(body, 1);
    if (cmd == 2 || cmd == 0) {
        if (body.length < 10) { return -1; };
        let tag = be32(body, 6);
        if (cmd == 0) { s.ok = false; };
        return tag;
    };
    if (cmd == 61 && body.length >= 20) {
        // REQUEST: tag, channel, bytes the server wants
        s.avail = s.avail + be32(body, 16);
        return -1;
    };
    if (cmd == 64 || cmd == 65) { s.ok = false; };
    -1
};

/** Sends `pkt` and waits for the reply to `tag`; the reply body or none. */
def call(s: Stream, pkt: [byte], tag: long) -> [byte]? {
    if (!io.succeeded(io.write_all(net.writer(s.socket!), pkt))) { return none; };
    while (true) {
        let r = read_packet(s.socket!);
        if (r == none) { return none; };
        if (r!.chan != 4294967295) { continue; };
        let got = handle(s, r!.body);
        if (got == tag) {
            if (r!.body.length >= 5 && be32(r!.body, 1) == 0) { return none; };
            return some(r!.body);
        };
    };
    none
};

/** Opens a playback stream of 16-bit samples: `rate` frames a second,
`channels` (1, 2 or 6), shown to the user as `name`. None if there is no audio
server or it refuses. */
def open(rate: long, channels: long, name: str = "y") -> Stream? {
    // Windows: waveOut uses a device handle, not a socket.
    if (os_call("y_os_audio_devs") > 0) {
        if (channels != 1 && channels != 2 && channels != 6) { return none; };
        let h = os_call("y_os_audio_open", rate, channels);
        if (h <= 0) { return none; };
        return some({ socket: none, device: h, chan: -1, avail: 0, tag: 0, ok: true, rate: rate, channels: channels });
    };
    let path = server_path();
    if (path == "") { return none; };
    let result = ipc.connect(path);
    if let io.Err _ = result { return none; };
    let c = result as net.Connected;
    let s: Stream = { socket: some(c.value), device: 0, chan: 0, avail: 0, tag: 1, ok: true, rate: rate, channels: channels };
    let cp = create_packet(2, rate, channels, name);
    if (cp.length == 0 || call(s, auth_packet(cookie()), 0) == none || call(s, name_packet(1, name), 1) == none) {
        net.close(c.value);
        return none;
    };
    let r = call(s, cp, 2);
    if (r == none || r!.length < 15) {
        net.close(c.value);
        return none;
    };
    s.chan = be32(r!, 11);
    s.tag = 3;
    // the server asks for data with REQUESTs; the first arrives with the reply
    // (the "missing" field) or just after
    if (r!.length >= 25) { s.avail = be32(r!, 21); };
    some(s)
};

/** Sends `pcm` (16-bit little-endian samples, channels interleaved), waiting
whenever the server's buffer is full; false if the stream has died. */
def write(s: Stream, pcm: [byte]) -> bool {
    if (s.chan == -1) {
        if (!s.ok) { return false; };
        if (pcm.length == 0) { return true; };
        let n = os_call("y_os_audio_write", s.device, &pcm[0], pcm.length);
        if (n != pcm.length) { s.ok = false; return false; };
        return true;
    };
    let off = 0;
    let frame = 2 * s.channels;
    while (off < pcm.length) {
        if (!s.ok) { return false; };
        if (s.avail <= 0) {
            let r = read_packet(s.socket!);
            if (r == none) { s.ok = false; return false; };
            if (r!.chan == 4294967295) { handle(s, r!.body); };
            continue;
        };
        let n = pcm.length - off;
        if (n > s.avail) { n = s.avail; };
        if (n > 65536) { n = 65536; };
        n = n - n % frame;
        if (n == 0) { n = frame; };
        let o: [byte] = [];
        u32(o, n);
        u32(o, s.chan);
        u32(o, 0);
        u32(o, 0);
        u32(o, 0);
        o += pcm[off:off + n];
        if (!io.succeeded(io.write_all(net.writer(s.socket!), o))) { s.ok = false; return false; };
        s.avail = s.avail - n;
        off = off + n;
    };
    true
};

/** Waits until everything written has been played. */
def drain(s: Stream) -> bool {
    if (s.chan == -1) { return s.ok; };
    if (!s.ok) { return false; }
    let p: [byte] = [];
    t_u32(p, 12);
    t_u32(p, s.tag);
    t_u32(p, s.chan);
    let tag = s.tag;
    s.tag = s.tag + 1;
    call(s, packet(p), tag) != none
};

/** Ends the stream and the connection. */
def close(s: Stream) -> long {
    s.ok = false;
    if (s.chan == -1) { return os_call("y_os_audio_close", s.device); };
    let err = net.close(s.socket!);
    if (err != none) { err!.code } else { 0 }
};

/** Plays `snd` to the end; false if there is no audio server or the sound has a
channel count the protocol layer here does not map. */
def play(snd: audio.Sound) -> bool {
    let st = open(snd.rate, snd.channels, "y");
    if (st == none) { return false; };
    let ok = write(st!, snd.pcm) && drain(st!);
    close(st!);
    ok
};
