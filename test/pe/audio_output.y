// Silence only. Pause the device before the first write so queue pressure
// and the software cursor are independent of machine speed.
import std.audio;
import std.syslib as dl;

def exercise() -> Result<void, audio.Error> {
    assert audio.open_stereo(0) is Err<audio.Error>;
    assert audio.open_stereo(384001) is Err<audio.Error>;
    if !audio.available() {
        assert audio.open_stereo() is Err<audio.Error>;
        return;
    }
    let pause = dl.sym("winmm.dll", "waveOutPause");
    let restart = dl.sym("winmm.dll", "waveOutRestart");
    let sleep = dl.sym("kernel32.dll", "Sleep");
    assert pause && restart && sleep;
    let out = try audio.open_stereo();
    let device = out.stream.device;
    assert !(dl.call1(pause, device) & 0xffffffff);
    let mix = new audio.Mixer();
    let source = mix.voice(audio.create(mix.rate, 1, mix.rate));
    assert out.pump(new audio.Mixer(44100)) is Err<audio.Error>;
    let queued = try out.pump(mix);
    assert queued == 3840 && source.phase == queued * mix.rate;
    for i in 0..8 { assert (try out.pump(mix)) == 0; }
    assert source.phase == queued * mix.rate;
    assert !(dl.call1(restart, device) & 0xffffffff);
    // Wait for at least one full turn of the ring, not a fixed latency.
    let more = 0;
    for i in 0..200 {
        dl.call1(sleep, 10);
        more += try out.pump(mix);
        if more >= queued { break }
    }
    assert more >= queued && source.phase == (queued + more) * mix.rate;
    assert !(dl.call1(pause, device) & 0xffffffff);
    let _ = try out.pump(mix);
    try out.close(); // reset and release queued headers, never drain
    assert out.pump(mix) is Err<audio.Error>;
    try out.close();
    let again = try audio.open_stereo(44100);
    try again.close();
}

if let { error: e } = exercise() { eprintln(e.message); exit(1); }
println("stereo queue ok");
