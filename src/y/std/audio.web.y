// Nonblocking output for a browser page. The page reports how much it still
// has to play; keep a short lead and never fill the queue until a write waits.
def web_queued(o: WaveOutput) -> long {
    let args: [long; 1] = [o.stream.device]
    os_call("y_os_host_call", o.base, &args[0], 1)
}

/** Open once, outside the frame loop. Setup is synchronous. A page starts
suspended; playback begins with the player's first click or key. */
def open_stereo(rate = 48000, name = "y") -> Result<Output, Error> {
    if rate <= 0 || rate > 384000 { fail { message: "invalid mixer rate" } }
    let key = struct.cstr("audio.queued")
    let probe = os_call("y_os_host_sym", &key[0], key.length - 1)
    if probe <= 0 || os_call("y_os_audio_devs") <= 0 { fail { message: "this browser has no audio output" } }
    let device = os_call("y_os_audio_open", rate, 2)
    if device <= 0 { fail { message: "failed to open audio device" } }
    let stream: Stream = { socket: none, device, chan: -1, avail: 0, tag: 0, ok: true, rate, channels: 2 }
    let out: WaveOutput = { stream, scratch: create(rate, 2, max(1, rate / 100)), base: probe, stride: 0, prepared: 0, next: 0, primed: false }
    out
}

/** Service one frame without waiting. Returns frames newly mixed (possibly
zero). A suspended page reports a full queue, so sources wait for it. */
def (o: Output) pump(m: Mixer) -> Result<long, Error> {
    let s = o.stream
    if !s.ok { fail { message: "audio output is closed" } }
    if m.rate != s.rate { fail { message: "mixer and output rates differ" } }
    if o is WaveOutput {
        let queued = web_queued(o)
        if queued < 0 { s.ok = false; fail { message: "audio device lost" } }
        let frames = o.scratch.frames()
        let mixed = 0
        // 120 ms covers several frames and the page's 20 ms reports.
        while queued < 120000 {
            render(m, o.scratch, 0, frames)
            try s.write(o.scratch.pcm)
            mixed += frames
            queued += frames * 1000000 / s.rate
        }
        return mixed
    }
    fail { message: "invalid audio output" }
}

/** Finish what is queued and disconnect. */
def (o: Output) close() -> Result<void, Error> { try o.stream.close(); }
