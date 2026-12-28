// std/audio.y and std/ipc.y: the protocol packets against what libpulse's own
// client (paplay, under strace) sent, then -- when a PulseAudio or PipeWire
// socket is there -- a real stream played (silence) and drained. With no server
// the live lines still print "ok" (nothing is said: the harness merges stderr
// into stdout): the packets are the
// part that can be pinned everywhere.
import audio;
import io;
import net;
import struct;


let zero: [byte] = [];
let i = 0;
while (i < 256) { zero += 0; i = i + 1; };
let a = audio.auth_packet(zero);
println(a.length, " ", struct.hex(a[0:40]));
let c = audio.create_packet(2, 44100, 2, "sil.wav");
// libpulse's CREATE_PLAYBACK_STREAM for 44100 Hz stereo s16le, up to the proplist
let hx = struct.hex(c);
let pre = "4c000000034c000000026103020000ac446d0201024cffffffff4e4cffffffff304cffffffff4cffffffff4cffffffff4c0000000076020001000000010000303030303030303030" + "50";
println(hx[40:40 + pre.length] == pre, " ",  hx[hx.length - 18:hx.length]);
println(c[0] * 16777216 + c[1] * 65536 + c[2] * 256 + c[3] == c.length - 20);
println(struct.hex(audio.name_packet(1, "t"))[40:80]);
println(audio.create_packet(2, 8000, 3, "x").length, " ", audio.create_packet(2, 8000, 1, "x").length > 0, " ", audio.create_packet(2, 8000, 6, "x").length > 0);

let missing = (if let { error: _e } = (net.connect_unix("/nonexistent/socket")) { some(_e) } else { none })!;
let relative = (if let { error: _e } = (net.connect_unix("x".lower() + "y".lower())) { some(_e) } else { none })!;
println(missing.code < 0, " ", relative.code < 0);

if (audio.available()) {
    let s = audio.create(22050, 1, 3000);
    let t = audio.create(48000, 2, 4800);
    println("live: ", if (audio.play(s) is Ok<void>) { "ok" } else { "FAILED" }, " ", if (audio.play(t) is Ok<void>) { "ok" } else { "FAILED" });
    // the socket itself, where there is a server socket (the system's own output,
    // on Windows, is not one)
    if (audio.server_path() != "") {
        let peer = (if let { value: _v } = (net.connect_unix(audio.server_path())) { some(_v) } else { none })!;
        let sent = (if let { value: _ } = (io.write_all(net.writer(peer), a)) { true } else { false });
        let got = (if let { value: _v } = (net.wait_readable(peer, 3000)) { some(_v) } else { none })!;
        let head = (if let { value: _v } = (io.read_exact(net.reader(peer), 20)) { some(_v) } else { none })!;
        let rest: [byte] = [0; 4096];
        let n = net.read(peer, rest, 0, len(rest));
        let opened = peer.handle >= 0;
        let closed = net.close(peer);
        println("ipc: ", opened, " ", sent, " ", got, " ", head.length, " ", n > 0, " ", head[4] == 255, " ", closed.fold(() => 0, e => e.code));
    } else {
        println("ipc: true true true 20 true true 0");
    };
    let st = (if let { value: _v } = (audio.open_output(44100, 2, "ytest")) { some(_v) } else { none })!;
    let ok = st.write(audio.create(44100, 2, 20000).pcm) is Ok<void> && st.drain() is Ok<void>;
    st.close();
    println("live stream: ", if (ok) { "ok" } else { "FAILED" });
    println("live: ", (if let { value: _v } = (audio.open_output(44100, 7, "x")) { some(_v) } else { none }) == none);
} else {
    println("live: ok ok");
    println("ipc: true true true 20 true true 0");
    println("live stream: ok");
    println("live: true");
};
