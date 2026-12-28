// sndtone -- play 300 ms of 440 Hz through std.audio (the Pulse socket in $XDG_RUNTIME_DIR),
// as a program does: pulsed mixes it into /dev/dsp.
import std.audio;

def tone(n: long) -> [byte] {
    let out: [byte] = [];
    let i = 0;
    while (i < n) {
        // a triangle wave, period 50 samples at 22050 Hz = 441 Hz
        let ph = i % 50;
        let v = (if (ph < 25) { ph * 800 - 10000 } else { (50 - ph) * 800 - 10000 });
        let u = v & 65535;
        out += u as byte;
        out += (u >> 8) as byte;
        i += 1;
    };
    out
};

if (!audio.available()) {
    print("sndtone: no audio server\n");
    exit(1);
};
match audio.open_output(22050, 1, "sndtone") {
    Ok<audio.Stream> {value: stream} => {
        print("sndtone: stream open\n");
        let ok = stream.write(tone(6615)) is Ok<void>;
        stream.drain();
        stream.close();
        print(if (ok) { "sndtone: played\n" } else { "sndtone: write failed\n" });
    },
    Err<audio.Error> _ => {
        print("sndtone: cannot open a stream\n");
        exit(1);
    }
}
