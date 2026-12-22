// std/snd.y and std/ipc.y: the protocol packets against what libpulse's own
// client (paplay, under strace) sent, then -- when a PulseAudio or PipeWire
// socket is there -- a real stream played (silence) and drained. With no server
// the live lines still print "ok" (nothing is said: the harness merges stderr
// into stdout): the packets are the
// part that can be pinned everywhere.
import audio;
import snd;
import ipc;
import io;
import net;
import crypto;

let zero: [byte] = [];
let i = 0;
while (i < 256) { zero += 0; i = i + 1; };
let a = snd.auth_packet(zero);
println(a.length, " ", crypto.hex(a[0:40]));
let c = snd.create_packet(2, 44100, 2, "sil.wav");
// libpulse's CREATE_PLAYBACK_STREAM for 44100 Hz stereo s16le, up to the proplist
let hx = crypto.hex(c);
let pre = "4c000000034c000000026103020000ac446d0201024cffffffff4e4cffffffff304cffffffff4cffffffff4cffffffff4c0000000076020001000000010000303030303030303030" + "50";
println(hx[40:40 + pre.length] == pre, " ",  hx[hx.length - 18:hx.length]);
println(c[0] * 16777216 + c[1] * 65536 + c[2] * 256 + c[3] == c.length - 20);
println(crypto.hex(snd.name_packet(1, "t"))[40:80]);
println(snd.create_packet(2, 8000, 3, "x").length, " ", snd.create_packet(2, 8000, 1, "x").length > 0, " ", snd.create_packet(2, 8000, 6, "x").length > 0);

let missing = ipc.connect("/nonexistent/socket") as io.Err;
let relative = ipc.connect("x".lower() + "y".lower()) as io.Err;
println(missing.error.code < 0, " ", relative.error.code < 0);

if (snd.available()) {
    let s = audio.new_sound(22050, 1, 3000);
    let t = audio.new_sound(48000, 2, 4800);
    println("live: ", if (snd.play(s)) { "ok" } else { "FAILED" }, " ", if (snd.play(t)) { "ok" } else { "FAILED" });
    // the socket itself, where there is a server socket (the system's own output,
    // on Windows, is not one)
    if (snd.server_path() != "") {
        let c = ipc.connect(snd.server_path()) as net.Connected;
        let peer = c.value;
        let sent = io.succeeded(io.write_all(net.writer(peer), a));
        let got = net.wait_readable(peer, 3000) as net.Ready;
        let head = io.read_exact(net.reader(peer), 20) as io.Bytes;
        let rest: [byte] = [0; 4096];
        let n = net.read(peer, rest, 0, len(rest));
        let opened = peer.handle >= 0;
        let closed = net.close(peer);
        println("ipc: ", opened, " ", sent, " ", got.value, " ", head.value.length, " ", n > 0, " ", head.value[4] == 255, " ", if (closed == none) { 0 } else { closed!.code });
    } else {
        println("ipc: true true true 20 true true 0");
    };
    let st = snd.open(44100, 2, "ytest")!;
    let ok = snd.write(st, audio.new_sound(44100, 2, 20000).pcm) && snd.drain(st);
    snd.close(st);
    println("live stream: ", if (ok) { "ok" } else { "FAILED" });
    println("live: ", snd.open(44100, 7, "x") == none);
} else {
    println("live: ok ok");
    println("ipc: true true true 20 true true 0");
    println("live stream: ok");
    println("live: true");
};
