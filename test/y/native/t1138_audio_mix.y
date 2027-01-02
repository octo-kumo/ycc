// Headless stereo mix and a fragmenting, back-pressured PulseAudio peer.
import std.audio;
import std.spatial as s;
import std.io;
import std.struct;

let m = new audio.Mixer(1000)
let tick = audio.create(1000, 1, 1)
tick.set_sample(0, 0, 10000)
let bus = new audio.Bus(0.5)
let v = m.voice(tick, s.vec3(2, 0, 0), bus)
v.looping = true
assert m.mix(0).frames() == 0
let first = m.mix(1)
assert first.channels == 2 && first.rate == 1000
assert first.sample(0, 0) == 0 && first.sample(0, 1) == 2500
// The default listener follows an explicitly supplied camera pose.
m.listener.position = s.vec3(1, 0, 0)
m.listener.orientation = s.quat(0, 0, 1, 0)
let turn = m.mix(2).concat(m.mix(3))
assert turn.sample(0, 0) == 1000 && turn.sample(0, 1) == 2000
assert turn.sample(4, 0) == 5000 && turn.sample(4, 1) == 0
let other = new audio.Listener(3.0, position: m.listener.position)
m.listeners = [m.listener, other]
let split = m.mix(5)
assert split.sample(4, 0) == 1250 && split.sample(4, 1) == 3750
other.weight = 0.0
m.listener.weight = 0.0
assert m.mix(5).sample(4, 0) == 0
m.listeners = []
m.listener.weight = 1.0
v.direction = s.vec3(1, 0, 0)
assert m.mix(5).sample(4, 0) == 0
v.direction = s.vec3(-1, 0, 0)
v.occlusion = 1.0
let blocked = m.mix(5).sample(4, 0)
assert blocked >= 999 && blocked <= 1000
v.occlusion = 0.0
bus.volume = 1.0
assert m.mix(5).sample(4, 0) == 10000
m.volume = 0.0
assert m.mix(5).sample(4, 0) == 0 && v.playing
v.stop()
m.volume = 1.0
assert m.mix(5).sample(4, 0) == 0 && !m.voices.length
println("listener, bus, direction, occlusion, focus")

// Floating accumulation clips only once. Non-spatial stereo is not folded.
let stereo = audio.create(1000, 2, 1)
stereo.set_sample(0, 0, 30000)
stereo.set_sample(0, 1, -30000)
m.voice(stereo)
m.voice(stereo)
let both = m.mix(1)
assert both.sample(0, 0) == 32767 && both.sample(0, 1) == -32768
assert m.voices.length == 0
m.voice(stereo)
m.voice(stereo)
m.voice(stereo.gain(-1.0))
assert m.mix(1).pcm == stereo.pcm
assert !m.voice(audio.create(1000, 1, 0)).playing
let slow = audio.create(500, 1, 2)
slow.set_sample(1, 0, 2000)
let repeat = m.voice(slow)
repeat.looping = true
let block = m.mix(3).concat(m.mix(3))
for i in 0..6 { assert block.sample(i, 0) == [0, 1000, 2000, 1000, 0, 1000][i] }
m.stop_all()
assert !repeat.playing && !m.voices.length
m.listener = new audio.Listener()
m.room = 1.0
m.voice(tick, s.vec3(-1, 0, 0))
let echo = m.mix(44)
assert echo.sample(0, 0) == 10000 && echo.sample(43, 1) == 4500
m.stop_all()
assert m.mix(50).pcm == struct.zeros(200)
println("stereo, clipping, looping, room, teardown")

assert audio.open_stereo(0) is Err<audio.Error>
// Windows links the waveOut pump instead (test/pe/audio_output.y).
if target.os == "windows" { exit(0) }

// Dispatch one REQUEST in three pieces, then force EAGAIN and a short send.
// No socket is opened; all callbacks are in memory.
let request = struct.u32be(20) + struct.u32be(4294967295) + struct.zeros(12)
for word in [61, 0, 7, 8] { request += 76; request += struct.u32be(word) }
let offset = 0
let ready = 7
let eof = false
let src: io.Reader = { read: (data, start, count) => {
    if eof { return 0 }
    if ready == offset { return -11 }
    let n = min(count, ready - offset)
    data[start:start + n] = request[offset:offset + n]
    offset += n
    n
} }
let sent: [byte] = []
let capacity = 0
let dst: io.Writer = { write: (data, start, count) => {
    if !capacity { return -11 }
    let n = min(count, capacity)
    sent += data[start:start + n]
    n
} }
let packet = audio.create(1000, 2, 7)
packet.pcm[4:8] = struct.u32be(7)
let out: audio.Output = {
    stream: { socket: some({ handle: -1 }), device: 0, chan: 7, avail: 0, tag: 3, ok: true, rate: 1000, channels: 2 },
    src, dst, input: struct.zeros(64), have: 0, body: 0, block: packet, sent: 0, pending: 0
}
let playback = new audio.Mixer(1000)
let source = playback.voice(slow)
assert out.pump(new audio.Mixer()) is Err<audio.Error>
assert out.pump(playback).fold(n => n, e => -1) == 0
ready = 30
assert out.pump(playback).fold(n => n, e => -1) == 0 && source.phase == 0
ready = request.length
assert out.pump(playback).fold(n => n, e => -1) == 2 && !sent.length
capacity = 11
assert out.pump(playback).fold(n => n, e => -1) == 0 && sent.length == 11
capacity = 28
assert out.pump(playback).fold(n => n, e => -1) == 0 && sent.length == 28
assert source.phase == 1000 && source.playing
assert struct.be32(sent, 0) == 8 && struct.be32(sent, 4) == 7
assert sent[20:] == struct.zeros(4) + struct.u16le(1000) + struct.u16le(1000)
eof = true
assert out.pump(playback) is Err<audio.Error> && !out.stream.ok
assert out.close() is Ok<void> && out.pump(playback) is Err<audio.Error>
println("fragmented requests, retry, disconnect")
