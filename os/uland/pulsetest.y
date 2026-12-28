// pulsetest [socket [pulsed]] -- exercise pulsed through std/audio.y's own stream code.
//
// Starts `pulsed -x -o dsp.out` (default /bin/pulsed) on `socket` (default /pulse.sock), so the
// PCM lands in dsp.out whatever sound card there is; plays through audio.write/drain and checks the
// bytes: one stream passes through unchanged, two streams (22050 and 44100 Hz) mix
// to the sum of their samples, an unknown command is refused, and EXIT ends the daemon.
import ulib;
import io;
import net;
import audio;

def be32(d: [byte], p: long) -> long {
    (d[p] << 24) | (d[p + 1] << 16) | (d[p + 2] << 8) | d[p + 3]
};

def nap(ms: long) -> void { syscall(7, 0, 0, ms); };

/** One command reply, skipping data frames and asynchronous requests. */
def call(socket: net.Socket, pkt: [byte]) -> [byte]? {
    if let { error: _ } = io.write_all(net.writer(socket), pkt) { return none; };
    let src = net.reader(socket);
    while (true) {
        let h: [byte]? = if let { value: v } = io.read_exact(src, 20) { some(v) } else { none };
        if (h == none) { return none; };
        let body: [byte]? = if let { value: v } = io.read_exact(src, be32(h!, 0)) { some(v) } else { none };
        if (body == none) { return none; };
        if (be32(h!, 4) == 4294967295 && len(body!) >= 10 && be32(body!, 1) != 61) { return body; };
    };
    none
};

def connect(path: str) -> net.Socket? {
    for i in 0..300 {
        if let { value: c } = net.connect_unix(path) { return some(c); };
        nap(20);
    };
    none
};

def open_stream(path: str, rate: long, ch: long) -> audio.Stream? {
    let peer = connect(path);
    if (peer == none) { return none; };
    let fd = peer!;
    let cookie: [byte] = [];
    let i = 0;
    while (i < 256) { cookie += 0; i = i + 1; };
    let a = call(fd, audio.auth_packet(cookie));
    let n = call(fd, audio.name_packet(1, "pulsetest"));
    let r = call(fd, audio.create_packet(2, rate, ch, "pulsetest"));
    if (a == none || n == none || r == none || be32(r!, 1) != 2 || len(r!) < 25) { net.close(fd); return none; };
    let s: audio.Stream = { socket: some(fd), device: 0, chan: be32(r!, 11), avail: be32(r!, 21), tag: 3, ok: true, rate: rate, channels: ch };
    some(s)
};

/** `frames` mono s16 samples, all `v`, or (v < 0) a ramp 0, 1, 2 ... */
def pcm(frames: long, v: long) -> [byte] {
    let b: [byte] = [];
    let i = 0;
    while (i < frames) {
        let x = if (v < 0) { i } else { v };
        b += x as byte;
        b += ((x >> 8) & 255) as byte;
        i = i + 1;
    };
    b
};

def s16(b: [byte], at: long) -> long {
    let v = b[at] | (b[at + 1] << 8);
    if (v >= 32768) { v - 65536 } else { v }
};

def put32(o: [byte], v: long) -> void {
    o += ((v >> 24) & 255) as byte;
    o += ((v >> 16) & 255) as byte;
    o += ((v >> 8) & 255) as byte;
    o += v as byte;
};

/** A bare control packet: command `cmd`, tag `tag`, no arguments. */
def command(cmd: long, tag: long) -> [byte] {
    let o: [byte] = [];
    put32(o, 10);
    put32(o, 4294967295);
    put32(o, 0);
    put32(o, 0);
    put32(o, 0);
    o += 76;
    put32(o, cmd);
    o += 76;
    put32(o, tag);
    o
};

def report(name: str, ok: bool) -> void {
    print((if (ok) { "ok " } else { "FAIL " }) + name + "\n");
};

let a = argv();
let path = if (len(a) > 1) { a[1] } else { "/pulse.sock" };
let daemon = if (len(a) > 2) { a[2] } else { "/bin/pulsed" };
ulib.unlink("dsp.out");
let pid = ulib.fork();
if (pid == 0) {
    ulib.exec(daemon, ["pulsed", "-x", "-o", "dsp.out", path], ulib.environ());
    exit(127);
};

// 1. a ramp through one stream arrives unchanged
let s1 = open_stream(path, 22050, 1);
report("create stream", s1 != none);
if (s1 == none) { exit(1); };
let ramp = pcm(4000, -1);
report("write", audio.write(s1!, ramp) is Ok<void>);
report("drain", audio.drain(s1!) is Ok<void>);
audio.close(s1!);
let out = ulib.read_all("dsp.out");
report("ramp passes through", out != none && len(out!) == 8000 && out![0:8000] == ramp);

// 2. two streams, 22050 and 44100 Hz, mix to the sum
let sa = open_stream(path, 22050, 1);
let sb = open_stream(path, 44100, 1);
report("two streams", sa != none && sb != none);
if (sa == none || sb == none) { exit(1); };
let pa = pcm(4000, 1000);
let pb = pcm(8000, 2000);
report("write a", audio.write(sa!, pa) is Ok<void>);
report("write b", audio.write(sb!, pb) is Ok<void>);
report("drain a", audio.drain(sa!) is Ok<void>);
report("drain b", audio.drain(sb!) is Ok<void>);
audio.close(sa!);
audio.close(sb!);
nap(100);
let out2 = ulib.read_all("dsp.out");
let sum = 0;
let frames = 0;
if (out2 != none) {
    let at = 8000;
    while (at + 1 < len(out2!)) {
        sum = sum + s16(out2!, at);
        frames = frames + 1;
        at = at + 2;
    };
};
let mixed_ok = sum == 12000000 && frames >= 4000 && frames <= 8000;
report("mixed sum", mixed_ok);
if (!mixed_ok) { print("  sum " + sum as str + " in " + frames as str + " frames\n"); };

// 3. an unknown command is refused; EXIT ends the daemon
let fd = connect(path)!;
let e = call(fd, command(99, 7));
report("unknown command refused", e != none && be32(e!, 1) == 0 && be32(e!, 6) == 7);
let x = call(fd, command(7, 8));
report("exit acknowledged", x != none && be32(x!, 1) == 2);
net.close(fd);
let w = ulib.wait_child();
report("daemon gone", w == pid);
exit(0);
